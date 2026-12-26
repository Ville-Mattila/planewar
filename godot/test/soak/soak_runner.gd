class_name SoakRunner
extends RefCounted
## TA-34 / GD-24: plays bot-vs-bot matches of a SoakConfig on the shipped offline path (MatchWorldBuilder + ServerSession) for
## `minutes` sim-minutes; a match that ends early is followed by one on the next seed (`stop` "match_end": the run ends
## with the first match instead). A config with `matches` > 0 (the 02 s18.1 balance configs) plays that many matches of at
## most `minutes` each. Every match carries a BalanceProbe whose fields join its `match` row. `lines` collects the report (SOAK_MINUTE, SOAK_ROW <json>, SOAK_FAIL, SOAK_END) for
## the caller to print and `tools/soak_report.py` to parse. Stops at the first failed check.

const SCHEMA: int = 1
const TICKS_PER_MINUTE: int = 1800

var config: SoakConfig
var lines: PackedStringArray = PackedStringArray()
var failure: String = ""
var done: bool = false
var sim_ticks: int = 0
var monitor: SoakMonitor = SoakMonitor.new()
var match_rows: Array[Dictionary] = []
var probe: BalanceProbe = null        ## of the running match
var probe_enabled: bool = true        ## false: tests compare the sim with and without the probe
var first_match: int = 0              ## global index of this run's first match (seed, map, rung), set before `advance`

var _content: ContentSet
var _session: ServerSession = null
var _seed: int = 0
var _teams: PackedInt32Array = PackedInt32Array()
var _match_ticks: int = 0
var _target_ticks: int = 0
var _need_end: bool = false            ## `stop` "match_end" on a full-length run
var _caps: CapsDef = null
var _all_us: PackedInt32Array = PackedInt32Array()
var _minute_us: PackedInt32Array = PackedInt32Array()
var _minute_p95: PackedInt32Array = PackedInt32Array()
var _probe_us: PackedInt32Array = PackedInt32Array()
var _limit_ticks: int = 0             ## per match, `matches` > 0 only
var _cut: bool = false                ## the bots were silenced (commands_until_s) since the last minute check
var _started_usec: int = 0


## `ticks` > 0 overrides `config.minutes` (short local runs and the unit test).
func _init(p_config: SoakConfig, content: ContentSet, ticks: int = 0) -> void:
	config = p_config
	_content = content
	_target_ticks = ticks if ticks > 0 else config.minutes * TICKS_PER_MINUTE
	_limit_ticks = _target_ticks
	_need_end = config.stop == "match_end" and ticks <= 0
	_seed = config.seed_value
	first_match = 0
	_started_usec = Time.get_ticks_usec()


## The world of the running match, null before the first tick.
func world() -> SimWorld:
	return _session.world() if _session != null else null


## The session of the running match, null between matches.
func session() -> ServerSession:
	return _session


## The SOAK_START line: what a crashed or hung run still says about itself.
func start_line() -> String:
	return "SOAK_START config=%s caps=%s map=%s slots=%d minutes=%d seed=%d sha=%s runner=%s" % [config.name,
		config.caps_profile, config.map_id, config.slots.size(), config.minutes, config.seed_value, _sha(), _runner_name()]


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
	var bad: String = _unknown_name()
	if bad != "":
		_fail(bad)
		return false
	_seed = config.seed_value + first_match + match_rows.size()
	var setup: MatchSetup = config.setup(_seed, first_match + match_rows.size())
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
	_session.map_id = String(setup.map_id)
	for s: MatchSlot in setup.slots:
		_session.add_bot(s.slot, s.difficulty)
	monitor.forget()
	_teams = setup.teams()
	_match_ticks = 0
	bad = _not_as_configured(w)
	if bad != "":
		_fail(bad)
		return false
	_cut = false
	probe = null
	if probe_enabled:
		probe = BalanceProbe.new(StringName(config.name), _seed)
		probe.bind(w, _content, setup, d, config.commander_only)
	return true


# A name the content does not have; the builders would silently play something else.
func _unknown_name() -> String:
	_caps = _content.match_rules.caps.get(config.caps_profile)
	if _caps == null:
		return "unknown caps profile '%s'" % config.caps_profile
	for tier: StringName in config.tiers():
		if not MatchConfig.is_tier(tier, _content):
			return "unknown difficulty '%s'" % tier
	for m: ModeDef in _content.modes:
		if m.id == config.mode:
			return ""
	return "unknown mode '%s'" % config.mode


# The started match against the config: the world's own caps and the registered bots.
func _not_as_configured(w: SimWorld) -> String:
	var got: Array[int] = []
	for t: int in _teams:
		var v: TeamStateView = w.view().team_state(t)
		got = [v.unit_cap, v.structure_cap, w.projectiles().live_cap, w.economy().salvage.cap]
		var want: Array[int] = [_caps.units, _caps.structures, _caps.projectiles, _caps.wrecks]
		if got != want:
			return "world caps %s (units, structures, projectiles, wrecks) are not profile '%s' %s" % [
				str(got), config.caps_profile, str(want)]
	if config.slots.size() > _caps.slots:
		return "%d slots, profile '%s' allows %d" % [config.slots.size(), config.caps_profile, _caps.slots]
	for slot: int in config.slots:
		if not _session.bot_slot.has(slot):
			return "bot of slot %d is not registered" % slot
	if _session.bot_slot.size() != config.slots.size():
		return "%d bots registered, %d configured" % [_session.bot_slot.size(), config.slots.size()]
	return ""


func _step() -> void:
	var w: SimWorld = _session.world()
	var before: int = w.tick()
	var t0: int = Time.get_ticks_usec()
	_session.tick()
	var us: int = Time.get_ticks_usec() - t0
	sim_ticks += 1
	_match_ticks += 1
	_observe_probe(w)
	var _a: bool = _all_us.push_back(us)
	var _b: bool = _minute_us.push_back(us)
	if w.tick() != before + 1:
		_fail("stall: the sim tick did not advance past %d" % before)
		return
	if us > config.stall_tick_ms * 1000:
		_fail("stall: tick %d took %d ms (limit %d)" % [w.tick(), floori(float(us) / 1000.0), config.stall_tick_ms])
		return
	monitor.observe(w)
	monitor.observe_bots(_session.ai(), config.slots)
	var bad: String = monitor.non_finite(w)
	if bad == "" and _match_ticks % SoakMonitor.SAMPLE_TICKS == 0:
		bad = monitor.non_finite_teams(w, _teams)
	if bad != "":
		_fail(bad)
		return
	if sim_ticks % TICKS_PER_MINUTE == 0 and not _minute():
		return
	if probe != null and config.commander_only and probe.possessions > 0:
		_fail("commander_only: a bot possessed a unit")
		return
	if config.commands_until_s > 0 and _match_ticks == config.commands_until_s * _content.rules.tick_hz:
		for s: int in config.slots:
			_session.ai().unschedule_bot(s)
		_cut = true
	_end_of_match()


func _observe_probe(w: SimWorld) -> void:
	if probe == null:
		return
	var t0: int = Time.get_ticks_usec()
	probe.on_tick(w.view(), _session.last_events)
	var _a: bool = _probe_us.push_back(Time.get_ticks_usec() - t0)


func _end_of_match() -> void:
	var ended: bool = _session.phase == Protocol.SessionPhase.ENDED
	var balance: bool = config.matches > 0
	var reached: bool = (_match_ticks >= _limit_ticks) if balance else (sim_ticks >= _target_ticks)
	if _need_end and not ended and reached:
		_fail("no match end within %d sim-minutes" % config.minutes)
		return
	if not (ended or reached):
		return
	_match_row(ended)
	_session = null
	var last: bool = match_rows.size() >= config.matches if balance \
			else (reached or (ended and config.stop == "match_end"))
	if last:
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
	var silent: PackedInt32Array = monitor.take_silent_bots(config.slots)
	if _cut or (config.commands_until_s > 0 and _match_ticks >= config.commands_until_s * _content.rules.tick_hz):
		silent.clear()
		_cut = false
	if moved < monitor.min_moved_m:
		_fail("stall: no unit moved during sim-minute %d" % m)
		return false
	if not silent.is_empty():
		_fail("no AI: bot slot(s) %s did not think in sim-minute %d" % [str(Array(silent)), m])
		return false
	return true


# The row of the current (or, on a failed start, the unstarted) match.
func _match_row(ended: bool) -> void:
	var w: SimWorld = world()
	var row: Dictionary = _row("match", _seed)
	row.merge({"match": first_match + match_rows.size() + 1, "ticks": _match_ticks if w != null else 0, "ended": ended,
		"ok": failure == "", "fail": failure, "winner_team": w.judge().winner() if ended else -1,
		"end_reason": w.judge().end_reason() if ended else -1})
	var p: BalanceProbe = probe if probe != null else BalanceProbe.new(StringName(config.name), _seed)
	if probe_enabled:
		row.merge(p.finish(w.judge().winner() if ended else -1))
		if _probed_map() != "":
			row["map"] = _probed_map()
	probe = null
	match_rows.append(row)
	_emit(row)


# The map of the probed match ("" without a probe): `maps` cycles, the config's `map` is only the default.
func _probed_map() -> String:
	return String(probe.ctx.setup.map_id) if probe != null and probe.ctx != null else ""


# The keys every row carries. `ts`: UTC, ISO 8601 with offset (what tools/perf_report.py reads).
func _row(type: String, row_seed: int) -> Dictionary:
	return {"type": type, "schema": SCHEMA, "ts": Time.get_datetime_string_from_system(true) + "+00:00",
		"sha": _sha(), "runner": _runner_name(), "seed": row_seed, "config": config.name,
		"caps_profile": String(config.caps_profile), "map": String(config.map_id), "mode": String(config.mode)}


func _finish() -> void:
	done = true
	var row: Dictionary = _row("run", config.seed_value + first_match)
	var cap: Dictionary = {}
	var reached: Dictionary = {}
	var peak: Dictionary = {"ships": monitor.peak_ships, "ground": monitor.peak_ground,
		"structures": monitor.peak_structures, "projectiles": monitor.peak_projectiles, "wrecks": monitor.peak_wrecks,
		"player_units": monitor.peak_player_units, "player_structures": monitor.peak_player_structures}
	if _caps != null:
		cap = {"units": _caps.units, "structures": _caps.structures, "projectiles": _caps.projectiles,
			"wrecks": _caps.wrecks, "slots": _caps.slots}
		reached = {"units": monitor.peak_player_units >= _caps.units,
			"structures": monitor.peak_player_structures >= _caps.structures,
			"projectiles": monitor.peak_projectiles >= _caps.projectiles, "wrecks": monitor.peak_wrecks >= _caps.wrecks}
	row.merge({"match": first_match + 1, "stop": config.stop, "matches_planned": config.matches, "match_limit_ticks": _limit_ticks,
		"probe_us": {"mean": _mean(_probe_us), "p95": SoakMonitor.percentile(_probe_us, 0.95),
			"max": SoakMonitor.percentile(_probe_us, 1.0)},
		"sim_ticks": sim_ticks, "matches": match_rows.size(), "ok": failure == "",
		"fail": failure, "wall_s": _wall_s(),
		"tick_us": {"p50": SoakMonitor.percentile(_all_us, 0.5), "p95": SoakMonitor.percentile(_all_us, 0.95),
			"p99": SoakMonitor.percentile(_all_us, 0.99), "max": SoakMonitor.percentile(_all_us, 1.0),
			"mean": _mean(_all_us)},
		"minute_p95_us": Array(_minute_p95), "peak": peak, "cap": cap, "cap_reached": reached})
	_emit(row)
	var _a: bool = lines.push_back("SOAK_END ticks=%d ok=%d" % [sim_ticks, 1 if failure == "" else 0])


static func _mean(values: PackedInt32Array) -> int:
	var total: int = 0
	for v: int in values:
		total += v
	return floori(float(total) / float(maxi(values.size(), 1)))


func _fail(why: String) -> void:
	failure = why
	var _a: bool = lines.push_back("SOAK_FAIL config=%s match=%d seed=%d: %s" % [config.name, first_match + match_rows.size() + 1,
		_seed, why])
	_match_row(false)
	_session = null
	_finish()


func _emit(row: Dictionary) -> void:
	var _a: bool = lines.push_back("SOAK_ROW %s" % JSON.stringify(row))


func _sha() -> String:
	return OS.get_environment("GITHUB_SHA")


func _runner_name() -> String:
	var n: String = OS.get_environment("RUNNER_NAME")
	return n if n != "" else "local"


func _wall_s() -> int:
	return floori(float(Time.get_ticks_usec() - _started_usec) / 1000000.0)
