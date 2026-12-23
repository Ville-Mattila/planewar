extends GdUnitTestSuite
## AI-29 perf note against 05 s10 (Commander bots / Adjutants row, <= 0.7 ms per slice): one human slot on `adjutant_assist`
## with every toggle on cradle, 10 min, one think per second. Timing is report-only off the pinned runner (PerfGate,
## R0 B.17 A-97); the think count is asserted hard.


class TimedAdjutant extends Adjutant:
	var us: PackedInt32Array = PackedInt32Array()

	func _think(slot: int, p: int, tick: int, view: SimView, sink: CommandSink) -> void:
		var t0: int = Time.get_ticks_usec()
		super._think(slot, p, tick, view, sink)
		var _a: bool = us.push_back(Time.get_ticks_usec() - t0)


func test_the_adjutant_think_stays_within_the_commander_row() -> void:
	var hook: Ai29Kit.Hook = Ai29Kit.Hook.new()
	var w: SimWorld = Ai29Kit.world(hook)
	var c: ContentSet = Ai29Kit.content()
	var bp: BookParams = Ai23Kit.params()
	var adj: TimedAdjutant = TimedAdjutant.new(AdjutantParams.from_content(c, bp), c, Ai23Kit.sites(), bp,
			EconomyParams.from_dict(c.bot_blocks["economy"], c, Ai29Kit.HZ),
			MilitaryParams.from_dict(c.bot_blocks["military"], c, Ai29Kit.HZ), (hook.driver.bot_brain() as CommanderBrain).economy)
	hook.driver.set_adjutant_runner(adj)
	hook.driver.set_adjutant(0, &"adjutant_assist", true, AdjutantParams.TOGGLES_ALL)
	for t: int in 10 * Ai29Kit.MIN:
		if t % Ai29Kit.MIN == 0:
			w.economy().economy.credit(0, 500, 300)
		var _a: int = Ai29Kit.run(w, 1)
	var sorted: PackedInt32Array = adj.us.duplicate()
	sorted.sort()
	var n: int = sorted.size()
	var sum: int = 0
	for v: int in sorted:
		sum += v
	var mean: float = float(sum) / float(maxi(n, 1))
	var p95: float = float(sorted[int(0.95 * float(n))]) if n > 0 else 0.0
	print("AI-29 perf: %d Adjutant thinks, mean %.0f us, p95 %.0f us, max %d us (budget 700 us)" % [n, mean, p95, sorted[n - 1]])
	assert_int(n).is_greater(500)
	assert_bool(PerfGate.check("test_ai29_adjutant_perf.think_mean", mean, 700.0, "05 s10 Adjutant row, 0.7 ms per slice")).is_true()
	assert_bool(PerfGate.check("test_ai29_adjutant_perf.think_p95", p95, 700.0, "05 s10 Adjutant row, p95 of one think")).is_true()
