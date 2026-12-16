extends GdUnitTestSuite
## AI-23 perf note: the Commander's think slice against 05 s10 / 03 s4.2 (Commander row: <= 0.7 ms per slice). The book
## think does one `BuildPlanner.load_view` (own and known structures from Perception), one `BookContext` fill over the own
## list, and at most `cmds_per_think` steps; `resolve_site` examines <= `scan_cap` (64) candidates against tens of own
## structures. Measured on the SC-41 opening (two bots, the six books in turn is SC-41's job; here vanguard_standard) from
## 0:00 to 5:00, one think per bot per second. Timing is report-only off the pinned runner (PerfGate, R0 B.17 A-97; best of 3
## runs of the mean); the think count is asserted hard. The numbers go to the PR.

const HZ: int = Ai23Kit.HZ


class TimedCommander extends CommanderBrain:
	var us: PackedInt32Array = PackedInt32Array()
	var watch_step: int = -1                       # AI-55: also time the thinks that start at this step
	var us_step: PackedInt32Array = PackedInt32Array()

	func think_bot(slot: int, tier: int, tick: int, view: SimView, sink: CommandSink) -> void:
		var r: BookRun = run_of(slot)
		var at: bool = r != null and not r.done and r.cursor == watch_step
		var t0: int = Time.get_ticks_usec()
		super.think_bot(slot, tier, tick, view, sink)
		var dt: int = Time.get_ticks_usec() - t0
		var _a: bool = us.push_back(dt)
		if at:
			var _b: bool = us_step.push_back(dt)


func _run() -> PackedInt32Array:
	var w: SimWorld = Ai23Kit.world(60)
	var cb: TimedCommander = TimedCommander.new(Ai23Kit.content(), Ai23Kit.params(), Ai23Kit.sites(), HZ)
	cb.set_books([Ai23Kit.book(&"vanguard_standard")])
	var _d: AiDriver = Ai23Kit.driver(w, cb, [0, 2])
	var _e: Array[SimEvent] = Ai23Kit.run(w, 300 * HZ)
	return cb.us


func test_think_slice_within_the_commander_row() -> void:
	var best_mean: float = INF
	var worst_p95: float = 0.0
	var worst_max: int = 0
	var n: int = 0
	for _i: int in 3:
		var us: PackedInt32Array = _run()
		var sorted: PackedInt32Array = us.duplicate()
		sorted.sort()
		var sum: int = 0
		for v: int in us:
			sum += v
		n = us.size()
		best_mean = minf(best_mean, float(sum) / float(n))
		worst_p95 = maxf(worst_p95, float(sorted[int(0.95 * float(n))]))
		worst_max = maxi(worst_max, sorted[n - 1])
	print("AI-23 perf: %d thinks per run, mean %.0f us (best of 3), p95 %.0f us, max %d us (budget 700 us)" % [n, best_mean, worst_p95, worst_max])
	assert_int(n).is_greater(500)
	assert_bool(PerfGate.check("test_commander_perf.think_mean", best_mean, 700.0, "05 s10 Commander row, 0.7 ms per slice")).is_true()
	assert_bool(PerfGate.check("test_commander_perf.think_p95", worst_p95, 700.0, "05 s10 Commander row, p95 per slice (AI-28)")).is_true()


# AI-55 worst case: an Outpost stamped on each slot's home-trap anchor blocks every Outpost candidate (they all lie within
# the 800 m spacing), so each think at the Outpost step scans the whole candidate spiral twice: `presence` (the resolved
# site, BLOCKED, then the anchor) and `build` (BLOCKED again: WAIT_SITE) until the step stalls out.
func test_think_slice_with_every_outpost_candidate_blocked() -> void:
	var book: OpeningBook = Ai23Kit.book(&"vanguard_standard")
	var step: int = -1
	for i: int in book.n_steps:
		if book.kind_of(i) == OpeningBook.Do.BUILD and book.def_of(i) == Ai23Kit.def(&"outpost") and step < 0:
			step = i
	assert_int(step).is_greater(0)
	var best_mean: float = INF
	var worst_max: int = 0
	var n: int = 0
	for _i: int in 3:
		var w: SimWorld = Ai23Kit.world(60)
		var pl: BuildPlanner = Ai23Kit.planner()
		for s: int in w.store().structures:
			pl.add_own(w.store().def_id[s], w.store().pos[s].normalized(), true)
		for slot: int in [0, 2]:
			var a: Vector3 = pl.anchor(book.token_of(step), slot, 0)
			assert_int(w.economy().build.stamp(slot, Ai23Kit.def(&"outpost"), Sphere.cell_of(a, Sphere.GRID_BUILD), 0, true)).is_greater(0)
		var cb: TimedCommander = TimedCommander.new(Ai23Kit.content(), Ai23Kit.params(), Ai23Kit.sites(), HZ)
		cb.set_books([book])
		cb.watch_step = step
		var _d: AiDriver = Ai23Kit.driver(w, cb, [0, 2])
		var _e: Array[SimEvent] = Ai23Kit.run(w, 300 * HZ)
		assert_int(cb.host.st_waits[CommanderHost.WAIT_SITE]).is_greater(0)   # the build met BLOCKED: the case is measured
		var sum: int = 0
		for v: int in cb.us_step:
			sum += v
			worst_max = maxi(worst_max, v)
		n = cb.us_step.size()
		best_mean = minf(best_mean, float(sum) / float(maxi(n, 1)))
	print("AI-55 perf: %d thinks at the blocked Outpost step per run, mean %.0f us (best of 3), max %d us (budget 700 us)" % [n, best_mean, worst_max])
	assert_int(n).is_greater(10)
	assert_bool(PerfGate.check("test_commander_perf.blocked_outpost_mean", best_mean, 700.0, "05 s10 Commander row, 0.7 ms per slice")).is_true()
