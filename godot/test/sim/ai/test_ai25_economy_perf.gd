extends GdUnitTestSuite
## AI-25 perf note against 05 s10 / 03 s4.2 (Commander row, <= 0.7 ms per slice). Two Hard bots on cradle (vanguard_standard,
## bulwark_standard) with a Commander configured as `AiSession.make` does (shipped blocks, books, military, economy),
## 0:00-10:00, one think per bot per second. Measured: the economy's share (`EconomyManager.think`) and the whole
## Commander think after the hand-over (`CommanderBrain.think_bot` with `BookRun.done`: the planner view, the book
## context, the economy and the military manager). The economy: one `EconomyCount.load` pass over the team's own list,
## the trap / field scans over the map's features (tens), at most one `resolve_site` / `resolve_at` (<= scan_cap
## candidates) and, on a Defence think, the TowerPlacer fan (tower_fan x tower_rings candidates, each scored against the
## planner's own list). Timing is report-only off the pinned runner (PerfGate, R0 B.17 A-97); the think counts are
## asserted hard. The numbers go to the PR.

const HZ: int = 30
const SLOTS: PackedInt32Array = [0, 2]


class TimedEconomy extends EconomyManager:
	var us: PackedInt32Array = PackedInt32Array()

	func think(slot: int, team: int, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, host: CommanderHost,
			run: BookRun, ctx: BookContext, tier: int = 1) -> void:
		var t0: int = Time.get_ticks_usec()
		super.think(slot, team, tick, v, perc, tmap, host, run, ctx, tier)
		var _a: bool = us.push_back(Time.get_ticks_usec() - t0)


class TimedCommander extends CommanderBrain:
	var us: PackedInt32Array = PackedInt32Array()     ## whole thinks of slots whose book handed over

	func think_bot(slot: int, tier: int, tick: int, view: SimView, sink: CommandSink) -> void:
		var r: BookRun = run_of(slot)
		var after: bool = r != null and r.done
		var t0: int = Time.get_ticks_usec()
		super.think_bot(slot, tier, tick, view, sink)
		if after:
			var _a: bool = us.push_back(Time.get_ticks_usec() - t0)


func test_economy_and_commander_think_within_the_commander_row() -> void:
	var w: SimWorld = Ai27Kit.world(25, SLOTS, [&"vanguard", &"bulwark"])
	var d: AiDriver = Ai27Kit.driver(w, SLOTS, 2, 2)
	var c: ContentSet = Ai27Kit.content()
	var bp: BookParams = Ai23Kit.params()
	var sites: MapSites = Ai23Kit.sites()
	var tc: TimedCommander = TimedCommander.new(c, bp, sites, HZ)
	var books: Array[OpeningBook] = []
	for b: OpeningBook in Ai23Kit.shipped_books():
		if b.id == &"vanguard_standard" or b.id == &"bulwark_standard":
			books.append(b)
	tc.set_books(books)
	var mp: MilitaryParams = MilitaryParams.from_dict(c.bot_blocks["military"], c, HZ)
	tc.set_military(MilitaryManager.new(mp, sites, bp.lock_s, HZ, c.entity_index))
	var ep: EconomyParams = EconomyParams.from_dict(c.bot_blocks["economy"], c, HZ)
	var te: TimedEconomy = TimedEconomy.new(ep, c, sites, tc.planner(), bp, HZ)
	te.set_production(ProductionManager.new(ProductionParams.from_content(c), ep.roster_queue_max, ep.reject_cool_ticks))   # AI-26: the roster rule is in the slice
	tc.set_economy(te)
	tc.set_governor(CommandGovernor.new(GovernorParams.from_content(c, bp)))   # AI-28: the shipped gate is in the slice
	d.set_brain(AiSession.BOT_CLASS, tc, true)
	var _h: int = Ai27Kit.run(w, 600 * HZ)
	var eco: Vector3 = _stats(te.us)
	var all: Vector3 = _stats(tc.us)
	print("AI-25 perf: %d economy thinks, mean %.0f us, p95 %.0f us, max %.0f us; tower candidates scored %d" % [te.us.size(),
			eco.x, eco.y, eco.z, te.towers.st_scored])
	print("AI-25 perf: %d whole Commander thinks after the hand-over, mean %.0f us, p95 %.0f us, max %.0f us (budget 700 us)" % [
			tc.us.size(), all.x, all.y, all.z])
	assert_int(te.us.size()).is_greater(500)
	assert_int(tc.us.size()).is_greater(500)
	assert_bool(PerfGate.check("test_ai25_economy_perf.think_mean", eco.x, 700.0, "05 s10 Commander row, 0.7 ms per slice")).is_true()
	assert_bool(PerfGate.check("test_ai25_economy_perf.commander_mean", all.x, 700.0, "05 s10 Commander row, the whole slice")).is_true()
	# AI-28 (05 s10 budgets are p95): the economy share against one slice; the whole think (book done: economy, production, military,
	# governor) runs in one tick here, where 05 s7.2 spreads a think over up to 3 ticks of <= 0.7 ms each, so its bound is 3 slices
	assert_bool(PerfGate.check("test_ai25_economy_perf.think_p95", eco.y, 700.0, "05 s10 Commander row, p95 of one slice")).is_true()
	assert_bool(PerfGate.check("test_ai25_economy_perf.commander_p95", all.y, 2100.0, "05 s7.2: 3 slices x 0.7 ms per think, p95")).is_true()


# (mean, p95, max) of `us`.
func _stats(us: PackedInt32Array) -> Vector3:
	var n: int = us.size()
	if n == 0:
		return Vector3.ZERO
	var sorted: PackedInt32Array = us.duplicate()
	sorted.sort()
	var sum: int = 0
	for v: int in us:
		sum += v
	return Vector3(float(sum) / float(n), float(sorted[int(0.95 * float(n))]), float(sorted[n - 1]))
