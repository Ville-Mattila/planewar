class_name SoakRunner
extends RefCounted
## TA-34: plays bot-vs-bot matches of a SoakConfig on the shipped offline path (MatchWorldBuilder + ServerSession) for
## `minutes` sim-minutes; a match that ends early is followed by one on the next seed. `lines` collects the report
## (SOAK_MINUTE, SOAK_ROW <json>, SOAK_FAIL, SOAK_END) for the caller to print and `tools/soak_report.py` to parse.
## Stops at the first failed check.

const SCHEMA: int = 1
const TICKS_PER_MINUTE: int = 1800

var config: SoakConfig
var lines: PackedStringArray = PackedStringArray()
var failure: String = ""
var done: bool = false
var sim_ticks: int = 0
var monitor: SoakMonitor = SoakMonitor.new()
var match_rows: Array[Dictionary] = []

var _content: ContentSet
var _session: ServerSession = null
var _seed: int = 0
var _teams: PackedInt32Array = PackedInt32Array()
var _match_ticks: int = 0
var _target_ticks: int = 0
var _all_us: PackedInt32Array = PackedInt32Array()
var _minute_us: PackedInt32Array = PackedInt32Array()
var _minute_p95: PackedInt32Array = PackedInt32Array()
var _started_usec: int = 0


## `ticks` > 0 overrides `config.minutes` (short local runs and the unit test).
func _init(p_config: SoakConfig, content: ContentSet, ticks: int = 0) -> void:
	config = p_config
	_content = content
	_target_ticks = ticks if ticks > 0 else config.minutes * TICKS_PER_MINUTE
	_seed = config.seed_value
	_started_usec = Time.get_ticks_usec()


## The world of the running match, null before the first tick.
func world() -> SimWorld:
	return _session.world() if _session != null else null


## Runs up to `n` ticks; false once the run is over (`done`), passed or failed.
func advance(n: int) -> bool:
	for _i: int in n:
		if done:
			break
		if _session == null and not _start_match():
			break
		_step()
	return not done


func _start_match() -> bool:
	var setup: MatchSetup = config.setup(_seed)
	var w: SimWorld = MatchWorldBuilder.build_world(setup, _content)
	if w == null:
		_fail("world: %s" % MatchWorldBuilder.last_error)
		return false
	var d: AiDriver = MatchWorldBuilder.make_driver(setup, _content, w)
	if d == null:
		_fail(MatchWorldBuilder.last_error)
		return false
	MatchWorldBuilder.register_kit_units(w, d)
	d.set_offline_profile(config.ai_offline)
	_session = ServerSession.new(w, _content, d)
	_session.map_id = String(config.map_id)
	for s: MatchSlot in setup.slots:
		_session.add_bot(s.slot, s.difficulty)
	monitor.forget()
	_teams = setup.teams()
	_match_ticks = 0
	return true


func _step() -> void:
	var w: SimWorld = _session.world()
	var before: int = w.tick()
	var t0: int = Time.get_ticks_usec()
	_session.tick()
	var us: int = Time.get_ticks_usec() - t0
	sim_ticks += 1
	_match_ticks += 1
	var _a: bool = _all_us.push_back(us)
	var _b: bool = _minute_us.push_back(us)
	if w.tick() != before + 1:
		_fail("stall: the sim tick did not advance past %d" % before)
		return
	if us > config.stall_tick_ms * 1000:
		_fail("stall: tick %d took %d ms (limit %d)" % [w.tick(), floori(float(us) / 1000.0), config.stall_tick_ms])
		return
	monitor.observe(w)
	var bad: String = monitor.non_finite(w)
	if bad == "" and _match_ticks % SoakMonitor.MOVE_SAMPLE_TICKS == 0:
		bad = monitor.non_finite_teams(w, _teams)
	if bad != "":
		_fail(bad)
		return
	if sim_ticks % TICKS_PER_MINUTE == 0 and not _minute():
		return
	var ended: bool = _session.phase == Protocol.SessionPhase.ENDED
	if ended or sim_ticks >= _target_ticks:
		_match_row(ended)
		_session = null
		_seed += 1
	if sim_ticks >= _target_ticks:
		_finish()


func _minute() -> bool:
	var m: int = floori(float(sim_ticks) / float(TICKS_PER_MINUTE))
	var moved: float = monitor.take_moved()
	var p95: int = SoakMonitor.percentile(_minute_us, 0.95)
	var st: EntityStore = _session.world().store()
	var _a: bool = _minute_p95.push_back(p95)
	var _b: bool = lines.push_back("SOAK_MINUTE %d tick_p95_us=%d tick_max_us=%d entities=%d projectiles=%d moved_m=%d wall_s=%d" % [
		m, p95, SoakMonitor.percentile(_minute_us, 1.0), st.live_count(), _session.world().projectiles().live_count(),
		roundi(moved), _wall_s()])
	_minute_us.clear()
	if moved < monitor.min_moved_m:
		_fail("stall: no unit moved during sim-minute %d" % m)
		return false
	return true


func _match_row(ended: bool) -> void:
	var w: SimWorld = _session.world()
	var row: Dictionary = {"type": "match", "schema": SCHEMA, "config": config.name, "map": String(config.map_id),
		"mode": String(config.mode), "caps_profile": String(config.caps_profile), "seed": _seed, "ticks": _match_ticks,
		"ended": ended, "winner_team": w.judge().winner() if ended else -1,
		"end_reason": w.judge().end_reason() if ended else -1}
	match_rows.append(row)
	_emit(row)


func _finish() -> void:
	done = true
	var total: int = 0
	for v: int in _all_us:
		total += v
	_emit({"type": "run", "schema": SCHEMA, "config": config.name, "caps_profile": String(config.caps_profile),
		"map": String(config.map_id), "seed": config.seed_value, "sim_ticks": sim_ticks, "matches": match_rows.size(),
		"ok": failure == "", "fail": failure, "wall_s": _wall_s(), "runner": OS.get_environment("RUNNER_NAME"),
		"sha": OS.get_environment("GITHUB_SHA"),
		"tick_us": {"p50": SoakMonitor.percentile(_all_us, 0.5), "p95": SoakMonitor.percentile(_all_us, 0.95),
			"p99": SoakMonitor.percentile(_all_us, 0.99), "max": SoakMonitor.percentile(_all_us, 1.0),
			"mean": floori(float(total) / float(maxi(_all_us.size(), 1)))},
		"minute_p95_us": Array(_minute_p95),
		"peak": {"ships": monitor.peak_ships, "ground": monitor.peak_ground, "structures": monitor.peak_structures,
			"projectiles": monitor.peak_projectiles}})
	var _a: bool = lines.push_back("SOAK_END ticks=%d ok=%d" % [sim_ticks, 1 if failure == "" else 0])


func _fail(why: String) -> void:
	failure = why
	var _a: bool = lines.push_back("SOAK_FAIL %s" % why)
	_finish()


func _emit(row: Dictionary) -> void:
	var _a: bool = lines.push_back("SOAK_ROW %s" % JSON.stringify(row))


func _wall_s() -> int:
	return floori(float(Time.get_ticks_usec() - _started_usec) / 1000000.0)
