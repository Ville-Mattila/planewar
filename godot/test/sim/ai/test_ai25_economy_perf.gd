extends GdUnitTestSuite
## AI-25 perf note: the reactive economy's share of the Commander think slice (05 s10 / 03 s4.2 Commander row, <= 0.7 ms
## per slice). Two Hard bots built the shipped way on cradle (vanguard_standard, bulwark_standard), 0:00-10:00; the
## economy runs from the 5:00 hand-over, one think per bot per second. One `EconomyCount.load` pass over the team's own
## list, the trap / field scans over the map's features (tens), at most one `resolve_site` / `resolve_at` (<= scan_cap
## candidates) and, on a Defence or Tech think, the TowerPlacer fan (tower_fan x tower_rings candidates, each scored
## against the planner's own list). Timing is report-only off the pinned runner (PerfGate, R0 B.17 A-97); the think count
## is asserted hard. The numbers go to the PR.

const HZ: int = 30
const SLOTS: PackedInt32Array = [0, 2]


class TimedEconomy extends EconomyManager:
	var us: PackedInt32Array = PackedInt32Array()

	func think(slot: int, team: int, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, host: CommanderHost,
			run: BookRun, ctx: BookContext) -> void:
		var t0: int = Time.get_ticks_usec()
		super.think(slot, team, tick, v, perc, tmap, host, run, ctx)
		var _a: bool = us.push_back(Time.get_ticks_usec() - t0)


func test_economy_think_within_the_commander_row() -> void:
	var w: SimWorld = Ai27Kit.world(25, SLOTS, [&"vanguard", &"bulwark"])
	var d: AiDriver = Ai27Kit.driver(w, SLOTS, 2, 2)
	var cb: CommanderBrain = Ai27Kit.commander(d)
	var c: ContentSet = Ai27Kit.content()
	var ep: EconomyParams = EconomyParams.from_dict(c.bot_blocks["economy"], c, HZ)
	var te: TimedEconomy = TimedEconomy.new(ep, c, Ai23Kit.sites(), cb.planner(), Ai23Kit.params(), HZ)
	cb.set_economy(te)
	var books: Array[OpeningBook] = []
	for b: OpeningBook in Ai23Kit.shipped_books():
		if b.id == &"vanguard_standard" or b.id == &"bulwark_standard":
			books.append(b)
	cb.set_books(books)
	var _h: int = Ai27Kit.run(w, 600 * HZ)
	var n: int = te.us.size()
	var sorted: PackedInt32Array = te.us.duplicate()
	sorted.sort()
	var sum: int = 0
	for v: int in te.us:
		sum += v
	var mean: float = float(sum) / float(maxi(n, 1))
	print("AI-25 perf: %d economy thinks, mean %.0f us, p95 %d us, max %d us; tower candidates scored %d (budget 700 us)" % [
			n, mean, sorted[int(0.95 * float(n))], sorted[n - 1], te.towers.st_scored])
	assert_int(n).is_greater(500)
	assert_bool(PerfGate.check("test_ai25_economy_perf.think_mean", mean, 700.0, "05 s10 Commander row, 0.7 ms per slice")).is_true()
