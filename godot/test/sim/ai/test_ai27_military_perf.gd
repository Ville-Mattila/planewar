extends GdUnitTestSuite
## AI-27 perf note: the military manager's share of the Commander think slice against 05 s10 / 03 s4.2 (Commander row:
## <= 0.7 ms per slice, book + military together; the book's share is test_commander_perf.gd). Two bots built the
## shipped way on cradle (seed 27, Hard cadence: one think per bot per second), 0:00 to 8:00: openings, hand-over,
## raids, sieges, defence and muster. Per think: one `ForcePool.load` over the team's own list, the bot's squads stepped
## (a handful), at most one plan (raid: <= `candidates` route risks; siege: the known structures binned per cell, then
## <= `candidates` picks). Timing is report-only off the pinned runner (PerfGate, R0 B.17 A-97); the think count and
## the planners' work counters are asserted hard. The numbers go to the PR.

const SLOTS: PackedInt32Array = [0, 2]
const MINUTES: int = 8


class TimedMilitary extends MilitaryManager:
	var us: PackedInt32Array = PackedInt32Array()
	var max_risks: int = 0
	var max_cells: int = 0

	func think(slot: int, team: int, tier: int, tick: int, v: SimView, perc: Perception, tmap: ThreatMap,
			host: CommanderHost, handed_over: bool) -> void:
		raids.stats_risks = 0
		sieges.stats_cells = 0
		var t0: int = Time.get_ticks_usec()
		super.think(slot, team, tier, tick, v, perc, tmap, host, handed_over)
		var _a: bool = us.push_back(Time.get_ticks_usec() - t0)
		max_risks = maxi(max_risks, raids.stats_risks)
		max_cells = maxi(max_cells, sieges.stats_cells)


func test_military_think_within_the_commander_row() -> void:
	var c: ContentSet = Ai27Kit.content()
	var w: SimWorld = Ai27Kit.world(27, SLOTS, [&"vanguard", &"bulwark"])
	var d: AiDriver = Ai27Kit.driver(w, SLOTS, SLOTS.size())
	var prm: MilitaryParams = MilitaryParams.from_dict(c.bot_blocks["military"], c, c.rules.tick_hz)
	var lock_s: float = BookParams.from_dict(c.bot_blocks["opening_book"]).lock_s
	var tm: TimedMilitary = TimedMilitary.new(prm, Ai23Kit.sites(), lock_s, c.rules.tick_hz, c.entity_index)
	Ai27Kit.commander(d).set_military(tm)
	var _h: int = Ai27Kit.run(w, MINUTES * 60 * Ai27Kit.HZ)
	var n: int = tm.us.size()
	var sorted: PackedInt32Array = tm.us.duplicate()
	sorted.sort()
	var sum: int = 0
	for v: int in tm.us:
		sum += v
	var mean: float = float(sum) / float(maxi(n, 1))
	print("AI-27 perf: %d military thinks, mean %.0f us, p95 %d us, max %d us; raids %d sieges %d; max route risks %d, max siege cells %d (budget 700 us per Commander slice)" % [
			n, mean, sorted[int(0.95 * float(n))], sorted[n - 1], tm.st_raids[0] + tm.st_raids[2],
			tm.st_sieges[0] + tm.st_sieges[2], tm.max_risks, tm.max_cells])
	assert_int(n).is_greater(MINUTES * 60 * SLOTS.size() - 120)             # one think per bot per second
	assert_int(tm.st_raids[0] + tm.st_raids[2]).is_greater(0)
	assert_int(tm.max_risks).is_less_equal(prm.candidates)                   # 05 s10: bounded planner work
	assert_int(tm.max_cells).is_less_equal(ThreatMap.CELLS + PlayerTable.SLOTS)
	assert_bool(PerfGate.check("test_ai27_military_perf.think_mean", mean, 700.0, "05 s10 Commander row, 0.7 ms per slice")).is_true()
