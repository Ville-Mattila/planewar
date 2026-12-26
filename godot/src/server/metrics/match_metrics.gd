class_name MatchMetrics extends RefCounted
## Builds the 04 s14 match metric samples `[name, {label: value}, number]` (NET-35). Sorting the TickBudget window is
## the only costly part, so `step` does one phase per tick and returns the whole set on the tick after the last one.

const QUANTILES: PackedFloat64Array = [0.5, 0.95, 0.99]
const QUANTILE_NAMES: PackedStringArray = ["0.5", "0.95", "0.99"]

var _phase: int = 0                               ## next TickBudget phase (TOTAL last) to sort
var _samples: Array[Array] = []
var _bytes_in: Dictionary[int, int] = {}          ## peer key -> link.bytes_in at the last set
var _last_ms: int = -1


## One slice of a set; empty until the set is complete (TickBudget.PHASE_COUNT + 2 calls).
func step(session: ServerSession, now_ms: int) -> Array[Array]:
	if _phase <= TickBudget.TOTAL:
		var us: PackedInt64Array = session.budget.quantiles_us(_phase, QUANTILES)
		var phase_name: String = TickBudget.NAMES[_phase] if _phase < TickBudget.PHASE_COUNT else "total"
		for q: int in QUANTILES.size():
			_add("pw_tick_ms", {"phase": phase_name, "quantile": QUANTILE_NAMES[q]}, float(us[q]) * 0.001)
		_phase += 1
		return []
	_match(session)
	_links(session, now_ms)
	var done: Array[Array] = _samples
	_samples = []
	_phase = 0
	return done


func _add(metric: String, labels: Dictionary, value: float) -> void:
	_samples.append([metric, labels, value])


func _match(session: ServerSession) -> void:
	var total: SessionStats = session.stats.with_live(session.peers())
	var clients: int = 0
	for p: ServerPeer in session.peers():
		clients += 1 if p.is_playing() and not p.spectating else 0
	_add("pw_entities", {}, session.feed.interest.all_ids.size())
	_add("pw_projectiles", {}, session.world().projectiles().live_count())
	_add("pw_clients", {}, clients)
	_add("pw_replay_bytes", {}, 0 if session.replay == null else session.replay.bytes_out)
	_add("pw_strikes_total", {}, total.strikes_total)
	for i: int in SessionStats.TIERS.size():
		_add("pw_snapshot_bytes", {"tier": SessionStats.TIERS[i]}, total.tier_bytes[i])
	for i: int in SessionStats.REASONS.size():
		_add("pw_keyframes_total", {"reason": SessionStats.REASONS[i]}, total.keyframes[i])
	for key: int in total.commands:
		var kind: String = str(Command.Kind.find_key(key >> 8)).to_lower()
		var result: String = str(CommandResult.Code.find_key(key & 0xFF)).to_lower()
		_add("pw_commands_total", {"kind": kind, "result": result}, total.commands[key])


# Per playing player link; the rates are bytes over the last second (out, the governor's window) and since the last set.
func _links(session: ServerSession, now_ms: int) -> void:
	var seconds: float = 0.0 if _last_ms < 0 else float(now_ms - _last_ms) * 0.001
	_last_ms = now_ms
	var seen: Dictionary[int, int] = {}
	for p: ServerPeer in session.peers():
		if not p.is_playing() or p.spectating:
			continue
		var labels: Dictionary = {"slot": str(p.link.slot)}
		var in_rate: float = 0.0
		if seconds > 0.0 and _bytes_in.has(p.key):
			in_rate = float(p.link.bytes_in - _bytes_in[p.key]) / seconds
		seen[p.key] = p.link.bytes_in
		_add("pw_bytes_out_per_s", labels, p.governor.rate_bps())
		_add("pw_bytes_in_per_s", labels, in_rate)
		_add("pw_rtt_ms", labels, p.wire().rtt_ms(p.link.conn))
		_add("pw_loss_pct", labels, p.governor.loss_estimate * 100.0)
		_add("pw_governor_level", labels, p.governor.level)
	_bytes_in = seen
