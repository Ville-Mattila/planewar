extends GdUnitTestSuite
## AI-15 perf note (05 s10: think slice 25 us per unit, act row 6 us per unit for a flying ship). 24 Haulers on AUTO ferry
## six Extractors to two Refineries on the flat datum (after 40 s every stage is in play: flights, landings, loads, takeoffs).
## The per-call cost of `think_one` and of an `act_batch` over all of them is timed, best of several batches. Timing bounds
## are report-only on hosted runners (R0 B.17 A-97, `PerfGate`); the work counters are hard: a stage choice (`stats_picks`,
## one structure-list scan) happens on the choice period of a stage start, never per think.

const HZ: int = 30
const UNITS: int = 24
const THINK_ROW_US: float = 25.0
const ACT_ROW_US: float = 6.0
const CI_FACTOR: float = 2.0
const BATCHES: int = 6


func _world() -> Array:
	var w: SimWorld = Ai15Kit.world(24)
	var d: AiDriver = Ai15Kit.driver(w)
	var _r1: int = Ai15Kit.put(w, &"refinery", 0, 0.0)
	var _r2: int = Ai15Kit.put(w, &"refinery", 0, -2500.0)
	for k: int in 6:
		var _e: int = Ai15Kit.extractor(w, 2000.0 + 400.0 * float(k), 8.0, 400.0)
	var ids: PackedInt32Array = PackedInt32Array()
	for i: int in UNITS:
		var p: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(300.0 * float(i % 8), 80.0 * float(i / 8)), 150.0)
		var _a: bool = ids.push_back(Ai15Kit.hauler(w, d, 0, p, Vector3(0, 40, 0), Vector3(0, 1, 0)))
	w._players.team_ice[0] = 0
	var _n: int = Ai15Kit.run(w, 40 * HZ)
	return [w, d, ids]


func _think_us(b: HaulerBrain, v: SimView, st: AiState, sink: CommandSink, ids: PackedInt32Array, tick: int) -> float:
	var best: float = INF
	for _k: int in BATCHES:
		var t0: int = Time.get_ticks_usec()
		for id: int in ids:
			b.think_one(id, v, st, sink, tick)
		best = minf(best, float(Time.get_ticks_usec() - t0) / float(maxi(ids.size(), 1)))
	return best


func _act_us(b: HaulerBrain, v: SimView, st: AiState, sink: CommandSink, ids: PackedInt32Array) -> float:
	var best: float = INF
	for _k: int in 30:
		var t1: int = Time.get_ticks_usec()
		for _j: int in 20:
			b.act_batch(ids, v, st, sink)
		best = minf(best, float(Time.get_ticks_usec() - t1) / float(20 * ids.size()))
	return best


func test_perf_hauler_think_and_act() -> void:
	var r: Array = _world()
	var w: SimWorld = r[0]
	var d: AiDriver = r[1]
	var ids: PackedInt32Array = r[2]
	var b: HaulerBrain = Ai15Kit.brain_of(d)
	var tags: Dictionary = {}
	var alive: int = 0
	for id: int in ids:
		alive += 1 if w.view().alive(id) else 0
		var t: int = w.view().ai_tag(id)
		tags[t] = int(tags.get(t, 0)) + 1
	var pk0: int = b.jobs.stats_picks
	var _n: int = Ai15Kit.run(w, 10 * HZ)
	var picks: int = b.jobs.stats_picks - pk0
	var sink: CommandSink = CommandSink.new()
	sink.bind(w._sink)
	var v: SimView = w.view()
	var think_us: float = INF
	var act_us: float = INF
	b.act_batch(ids, v, d.state, sink)
	for k: int in BATCHES + 1:
		var t0: int = Time.get_ticks_usec()
		for id: int in ids:
			b.think_one(id, v, d.state, sink, w.tick() + 1)
		var us: float = float(Time.get_ticks_usec() - t0) / float(UNITS)
		if k > 0:
			think_us = minf(think_us, us)
	act_us = _act_us(b, v, d.state, sink, ids)
	var fly: PackedInt32Array = PackedInt32Array()
	var land: PackedInt32Array = PackedInt32Array()
	for id: int in ids:
		if w.view().alive(id):
			var _p: bool = (land if d.state.sub[EntityId.slot(id)] != 0 else fly).push_back(id)
	print("AI-15 perf split (act): %d flying %.2f us, %d in a stage landing / down %.2f us; (think) flying %.1f us, landing / down %.1f us"
		% [fly.size(), _act_us(b, v, d.state, sink, fly) if fly.size() > 0 else 0.0, land.size(), _act_us(b, v, d.state, sink, land) if land.size() > 0 else 0.0,
		_think_us(b, v, d.state, sink, fly, w.tick() + 1), _think_us(b, v, d.state, sink, land, w.tick() + 1)])
	print("AI-15 perf (%d Haulers, %d alive, tags %s; best of %d batches): think %.1f us (row %.1f), act %.2f us (row %.1f); 10 s: %d stage choices"
		% [UNITS, alive, str(tags), BATCHES, think_us, THINK_ROW_US, act_us, ACT_ROW_US, picks])
	assert_int(alive).is_equal(UNITS)   # no collision death in the flying / landing mix (review round 1)
	assert_int(picks).is_less_equal(UNITS * 10 * HZ / d.think_period() / 2)   # never one per think
	var cite: String = "05 s10 think 25 us, act 6 us"
	assert_bool(PerfGate.check("test_hauler_perf.think", think_us, THINK_ROW_US * CI_FACTOR, cite)).is_true()
	assert_bool(PerfGate.check("test_hauler_perf.act", act_us, ACT_ROW_US * CI_FACTOR, cite)).is_true()
