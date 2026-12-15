extends GdUnitTestSuite
## AI-26 perf note against 05 s10 / 03 s4.2 (Commander row, <= 0.7 ms per slice): the production manager's share. Two Hard
## bots on cradle (vanguard_standard, bulwark_standard) built by `AiSession.make`, 0:00-10:00, one think per bot per second;
## measured: `ProductionManager.think` per call (after the hand-over the roster rule runs every think). One think reads the
## tier row's roster (<= 7 entries, tried by bitmask), `EconomyCount` counts (no scan: the economy's single own-list pass
## fills them), at most one `SimView.production_queue` read per tried class and, when it sends, one factory scan in
## `CommanderHost.produce`. Timing is report-only off the pinned runner (PerfGate, R0 B.17 A-97); the think count is
## asserted hard. The numbers go to the PR.

const HZ: int = 30
const SLOTS: PackedInt32Array = [0, 2]


class TimedProduction extends ProductionManager:
	var us: PackedInt32Array = PackedInt32Array()
	var sent: int = 0

	func think(slot: int, tier: int, tick: int, v: SimView, cnt: EconomyCount, free_ore: float, free_ice: float, host: CommanderHost) -> float:
		var t0: int = Time.get_ticks_usec()
		var r: float = super.think(slot, tier, tick, v, cnt, free_ore, free_ice, host)
		var _a: bool = us.push_back(Time.get_ticks_usec() - t0)
		sent += 1 if r > 0.0 else 0
		return r


func test_the_roster_think_is_a_small_share_of_the_commander_row() -> void:
	var w: SimWorld = Ai27Kit.world(26, SLOTS, [&"vanguard", &"bulwark"])
	var d: AiDriver = Ai27Kit.driver(w, SLOTS, 2, 2)
	var cb: CommanderBrain = Ai27Kit.commander(d)
	var books: Array[OpeningBook] = []
	for b: OpeningBook in Ai23Kit.shipped_books():
		if b.id == &"vanguard_standard" or b.id == &"bulwark_standard":
			books.append(b)
	cb.set_books(books)
	var e: EconomyManager = cb.economy
	var tp: TimedProduction = TimedProduction.new(e.production.prm, e.prm.roster_queue_max, e.prm.reject_cool_ticks)
	e.set_production(tp)
	var _h: int = Ai27Kit.run(w, 600 * HZ)
	var n: int = tp.us.size()
	var sorted: PackedInt32Array = tp.us.duplicate()
	sorted.sort()
	var sum: int = 0
	for u: int in tp.us:
		sum += u
	var mean: float = float(sum) / float(maxi(n, 1))
	print("AI-26 perf: %d roster thinks, mean %.0f us, p95 %.0f us, max %.0f us; PRODUCE sent %d" % [n, mean,
			float(sorted[int(0.95 * float(n))]) if n > 0 else 0.0, float(sorted[n - 1]) if n > 0 else 0.0, tp.sent])
	assert_int(n).is_greater(500)
	assert_int(tp.sent).is_greater(0)
	assert_bool(PerfGate.check("test_ai26_production_perf.think_mean", mean, 700.0, "05 s10 Commander row, 0.7 ms per slice")).is_true()
