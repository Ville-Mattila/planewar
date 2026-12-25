class_name AiDriver extends SimAiHook
## The AI's tick-order step 3 (05 s4.3, R0 B.5): class-batched autopilot thinks (when `(tick + stagger) % P == 0`; `wake` forces
## one on the next `on_tick`, at most once per `WAKE_MIN_GAP` ticks), per-tick acts over the whole class batch, the staggered
## Commander bot thinks and the overlays SAFETY / RECOVER_CEILING (AI-08: the overlay's input wins, the entity does not think
## until it ends). No per-entity objects, no allocation per tick (03 s4.2, 6.0 ms). Periods: constructor arguments (A-43).

const MAX_CLASSES: int = 16
const WAKE_MIN_GAP: int = 5
const FORMAT: int = 3                   ## AI-23: + the bot brain's section (FORMAT 1 and 2 bytes are refused)

var state: AiState = AiState.new()

var _sink: CommandSink = CommandSink.new()
var _rng: Rng = null
var _base_period: int = 10
var _cut_period: int = 15
var _bots_t: AiBots
var _offline: bool = false
var _rung1: bool = false
var _reg_counter: int = 0
var _batches: Array[AiBatch] = []
var _brains: Array[AiBrain] = []
var _bot_brain: AiBrain = null
var _adj: Adjutant = null               ## AI-29: the Adjutant / caretaker runner (null: none)
var _class_table: PackedByteArray = PackedByteArray()   ## def id -> class (AiClassTable); empty: events register nothing
var _adopt: bool = false                ## BUG-8: set by a restore; the next on_tick registers finished structures the bytes lack
var _dead: PackedInt32Array = PackedInt32Array()
var _stats_thinks: int = 0
var _stats_bot_thinks: int = 0
var _stats_us: int = 0
var _stats_ticks: int = 0
var _stats_overlay_ticks: int = 0
var _ov_params: Array[OverlayParams] = []
var _terrain: Terrain = Terrain.new()   ## the flat datum until the session passes the map's terrain
var _ov_ids: PackedInt32Array = PackedInt32Array()
var _probe: ProbeResult = ProbeResult.new()
var _ov_in: PilotInput = PilotInput.new()
var _intel: TeamIntel = null            ## AI-22: per-team perception + threat map (null: none, no cost)


func _init(rng: Rng = null, think_period_ticks: int = 10, cut_period_ticks: int = 15,
		bot_periods: PackedInt32Array = PackedInt32Array([90, 30, 30, 30])) -> void:
	_rng = (rng if rng != null else Rng.new(0)).fork(&"ai")
	_base_period = maxi(think_period_ticks, 1)
	_cut_period = maxi(cut_period_ticks, 1)
	_bots_t = AiBots.new(bot_periods)
	for c: int in MAX_CLASSES:
		_batches.append(AiBatch.new())
		_brains.append(null)
		_ov_params.append(null)


## Autopilot think period P in ticks: the cut period offline (Lite) or under cut-ladder rung 1, else the default.
func think_period() -> int:
	return _cut_period if (_offline or _rung1) else _base_period


## Offline web/mobile (05 s10, R0 C1-01): every class thinks every `cut_period_ticks` (15).
func set_offline_profile(lite: bool) -> void:
	_offline = lite


## 03 s4.3 cut-ladder rung 1 (default `sim_budget_profile` [1, 2]): autopilot think every `cut_period_ticks`.
func set_cut_rung1(on: bool) -> void:
	_rung1 = on


## The deterministic AI sub-stream, `Rng.fork(&"ai")`.
func ai_rng() -> Rng:
	return _rng


## Brain for class `cls` (null = none). Also receives `think_bot` for bots when set with `bot = true`.
func set_brain(cls: int, brain: AiBrain, bot: bool = false) -> void:
	_brains[cls] = brain
	if brain != null:
		brain.bind_rng(_rng)
		brain.bind_intel(_intel)
		if brain.counts_targets():
			state.counted_class = cls
	if bot:
		_bot_brain = brain


## AI-29: the Adjutant runner (05 s8); `AiSession.make` sets it. Its state is the last section of `serialize`.
func set_adjutant_runner(a: Adjutant) -> void:
	_adj = a
	if a != null:
		a.bind_intel(_intel)


func adjutant() -> Adjutant: return _adj


## 05 s1.3: the system path of SET_ADJUTANT (campaign assist, offline defaults): profile id `adjutant_assist` /
## `adjutant_caretaker` / `adjutant_economy` for `slot`; `enabled` false turns it off. A later SET_ADJUTANT of the player
## replaces it. An unknown id or a bad slot is `Log.error` and no change.
func set_adjutant(slot: int, profile_id: StringName, enabled: bool, toggles: int) -> void:
	var p: int = AdjutantParams.PROFILE_IDS.find(String(profile_id))
	if _adj == null or p < 0 or slot < 0 or slot >= PlayerTable.SLOTS:
		Log.error(&"ai", "set_adjutant: slot %d or profile '%s' is not an Adjutant row of bot_profiles" % [slot, profile_id])
		return
	_adj.set_profile(slot, p if enabled else -1, toggles)


## Overlay parameters of class `cls` (null: no overlays); the session builds them with `OverlayParams.for_ship` / `for_ground`.
func set_overlay_params(cls: int, p: OverlayParams) -> void:
	_ov_params[cls] = p


## The terrain the overlays probe: the session passes `SimWorld.terrain()` after `load_map` (read-only, public map
## data, not a vision cheat). Default: the flat datum.
func set_terrain(t: Terrain) -> void: _terrain = t


## AI-22: the per-team intel (05 s6 sampler; s7.4 map) the driver refreshes at 1 Hz per tracked team, before the
## brains of the tick. Session configuration (tables and profile); the tracked teams and their state are S4 bytes.
func set_intel(intel: TeamIntel) -> void:
	_intel = intel
	for br: AiBrain in _brains:
		if br != null:
			br.bind_intel(intel)   # AI-14: brains read the team map / perception
	if _adj != null:
		_adj.bind_intel(intel)


## Team `team`'s threat map (null without intel or when the team is not tracked). Read only.
func threat_map(team: int) -> ThreatMap:
	return _intel.threat_map(team) if _intel != null else null


## Team `team`'s perception (null without intel or when the team is not tracked). Read only.
func perception(team: int) -> Perception:
	return _intel.perception(team) if _intel != null else null


## Registers entity `id` in class batch `cls`; false if invalid or already registered (slot taken).
func register(id: int, cls: int) -> bool:
	var s: int = EntityId.slot(id)
	if cls < 0 or cls >= MAX_CLASSES or s <= 0 or s >= state.capacity or state.cls[s] != AiState.NO_CLASS:
		return false
	var _ok: bool = _batches[cls].add(id)
	state.cls[s] = cls
	state.eid[s] = id
	state.stagger[s] = _reg_counter
	_reg_counter = (_reg_counter + 1) & 0x3FFFFFFF
	return true


## Drops entity `id` and resets its AI state; false if it was not registered under that id.
func unregister(id: int) -> bool:   # its path ticket is released at the end of on_tick
	var s: int = EntityId.slot(id)
	if s <= 0 or s >= state.capacity or state.cls[s] == AiState.NO_CLASS or state.eid[s] != id:
		return false
	var _ok: bool = _batches[state.cls[s]].remove(id)
	if state.path_ticket[s] >= 0: var _d: bool = state.ground.dropped.push_back(state.path_ticket[s])
	state.clear_slot(s)
	return true


## Event wake: forces a think at the next `on_tick`. Rate-limited to one accepted wake per `WAKE_MIN_GAP` ticks per
## entity; returns whether it was accepted.
func wake(id: int, tick: int) -> bool:
	var s: int = EntityId.slot(id)
	if s <= 0 or s >= state.capacity or state.cls[s] == AiState.NO_CLASS or state.eid[s] != id:
		return false
	if tick - state.last_wake[s] < WAKE_MIN_GAP:
		return false
	state.last_wake[s] = tick
	state.wake_pending[s] = 1
	return true


## The def -> class table `on_event` registers by (`AiClassTable.from_content`), set after `load_map`; empty: rigs `register`.
func set_class_table(table: PackedByteArray) -> void: _class_table = table


## Feeds one drained sim event: SPAWN / BUILD_DONE registers an AI-driven def (A-71, BUG-8); HIT wakes it; DEATH unregisters
## and wakes its targeters; BOMB_IMPACT goes to `on_impact` (AI-18); POSSESSED marks it (AI-08); ALERT -> DockedMode (AI-45).
func on_event(ev: SimEvent) -> void:
	if ev.kind == SimEvent.Kind.SPAWN or ev.kind == SimEvent.Kind.BUILD_DONE:   # both: a = entity, b = def
		var c: int = AiClassTable.class_of(_class_table, ev.b)
		if c != AiClassTable.NONE:
			var _r: bool = register(ev.a, c)
	elif ev.kind == SimEvent.Kind.HIT:
		var _w: bool = wake(ev.a, ev.tick)
		var at: int = EntityId.slot(ev.b)   # AI-17: the attacker's last hit (tower scoring), registered attackers only
		if at > 0 and at < state.capacity and state.cls[at] != AiState.NO_CLASS and state.eid[at] == ev.b:
			state.hits.record(at, ev.tick, ev.a, ev.team, ev.pos)
	elif ev.kind == SimEvent.Kind.POSSESSED:
		var s: int = EntityId.slot(ev.a)
		if s > 0 and s < state.capacity and state.cls[s] != AiState.NO_CLASS and state.eid[s] == ev.a:
			Overlays.clear(state, s)
			state.ov_flags[s] = state.ov_flags[s] | AiState.OV_POSSESSED
	elif ev.kind == SimEvent.Kind.ALERT:
		DockedMode.note_alert(state, ev, _brains)
	elif ev.kind == SimEvent.Kind.BOMB_IMPACT:   # AI-18: to every class whose brain hears impacts (rare events)
		for c: int in MAX_CLASSES:
			if _brains[c] != null and _brains[c].hears_impacts():
				for id: int in _batches[c].ids:
					if _brains[c].on_impact(id, ev, state):
						var _w3: bool = wake(id, ev.tick)
	elif ev.kind == SimEvent.Kind.SALVAGE_DELIVERED:   # AI-15: the delivering hauler's brain (A-108)
		var hs: int = EntityId.slot(ev.a)
		if hs > 0 and hs < state.capacity and state.cls[hs] != AiState.NO_CLASS and state.eid[hs] == ev.a:
			if _brains[state.cls[hs]] != null and _brains[state.cls[hs]].hears_salvage() and _brains[state.cls[hs]].on_salvage(ev.a, ev, state):
				var _w4: bool = wake(ev.a, ev.tick)
	elif ev.kind == SimEvent.Kind.DEATH:
		var _u: bool = unregister(ev.a)
		for b: AiBatch in _batches:
			for id: int in b.ids:
				if state.target[EntityId.slot(id)] == ev.a:
					var _w2: bool = wake(id, ev.tick)


## Schedules Commander bot (or Adjutant) `slot` of difficulty tier 0..3 (easy, normal, hard, brutal).
func schedule_bot(slot: int, tier: int) -> void: _bots_t.schedule(slot, tier)


## 05 s1.3 (R0 A-181): bot `slot` of tier id `profile_id` (easy, normal, hard, brutal) scheduled; an unknown or `adjutant_*` id
## or a bad slot is `Log.error` and no change.
func add_bot(slot: int, profile_id: StringName) -> void:
	var t: int = _bots_t.tier_of(profile_id)
	if t < 0 or slot < 0 or slot >= PlayerTable.SLOTS:
		Log.error(&"ai", "add_bot: slot %d or profile '%s' is not a tier row of bot_profiles" % [slot, profile_id])
		return
	schedule_bot(slot, t)


func unschedule_bot(slot: int) -> void: _bots_t.unschedule(slot)
func set_bot_script(slot: int, script_id: StringName) -> bool: return _bot_brain != null and _bot_brain.set_bot_script(slot, script_id)   # AI-34, 05 s7.10


## The `bot_profiles` tier ids `add_bot` resolves (`AiSession.make` binds the session's content).
func bind_profiles(c: ContentSet) -> void: _bots_t.bind_profiles(c)
## The Commander brain (`set_brain` with `bot`), null without one; read-only use.
func bot_brain() -> AiBrain: return _bot_brain
## Whether bot `slot` of `tier` thinks on `tick`: (tick + 4 * slot) % P == 0, P = 90 / 30 / 30 / 30.
func bot_due(slot: int, tier: int, tick: int) -> bool: return _bots_t.due(slot, tier, tick)


func on_tick(tick: int, view: SimView, sink: CommandSinkBase) -> void:
	var t0: int = Time.get_ticks_usec()
	_sink.bind(sink)
	_sink.reset_counters()
	_adopt = _adopt and AiClassTable.adopt_finished(self, _class_table, view)
	if _intel != null:
		_intel.step(tick, view)
	var p: int = think_period()
	for c: int in MAX_CLASSES:
		var brain: AiBrain = _brains[c]
		var b: AiBatch = _batches[c]
		var op: OverlayParams = _ov_params[c]
		if b.ids.is_empty() or (brain == null and op == null):
			continue
		var nov: int = Overlays.scan(b.ids, view, state, op, tick, p, _ov_ids) if op != null else 0
		if brain != null:
			var n: int = _collect_due(b, tick, p, view)
			if n > 0:
				brain.think_batch(b.due, n, view, state, _sink, tick)
			brain.act_batch(b.ids, view, state, _sink)
		for i: int in nov:
			if Overlays.run(_ov_ids[i], view, state, op, _terrain, _sink, tick, _probe, _ov_in):
				_sink.end_overlay(_ov_ids[i])
				var _w: bool = wake(_ov_ids[i], tick)
		_stats_overlay_ticks += nov
	state.ground.release_dropped(_sink)
	_bots(tick, view)
	if _adj != null:
		_adj.step(tick, view, _sink)
	_stats_us += Time.get_ticks_usec() - t0
	_stats_ticks += 1


## Fills `b.due` with the ids that think this tick; clears wake flags; drops dead ones. Returns the count.
func _collect_due(b: AiBatch, tick: int, p: int, view: SimView) -> int:
	var n: int = 0
	var dead: int = 0
	for id: int in b.ids:
		var s: int = EntityId.slot(id)
		if (tick + state.stagger[s]) % p != 0 and state.wake_pending[s] == 0:
			continue
		state.wake_pending[s] = 0
		if not view.alive(id):
			if _dead.size() <= dead:
				var _e: int = _dead.resize(dead + 1)
			_dead[dead] = id
			dead += 1
		elif view.control_state(id) != ControlMachine.State.POSSESSED and state.overlay[s] == Overlays.NONE:
			b.due[n] = id
			n += 1
	for i: int in dead:
		var _u: bool = unregister(_dead[i])
	_stats_thinks += n
	return n


func _bots(tick: int, view: SimView) -> void:
	if _bot_brain == null:
		return
	for i: int in _bots_t.slot.size():
		if _bots_t.due(_bots_t.slot[i], _bots_t.tier[i], tick):
			_bot_brain.think_bot(_bots_t.slot[i], _bots_t.tier[i], tick, view, _sink)
			_stats_bot_thinks += 1


## Counters for perf tests: autopilot thinks, bot thinks, ticks, total and mean µs per tick, last-tick sink counters.
func stats() -> Dictionary:
	return {"thinks": _stats_thinks, "bot_thinks": _stats_bot_thinks, "ticks": _stats_ticks, "us": _stats_us,
		"us_per_tick": float(_stats_us) / float(maxi(_stats_ticks, 1)), "submits": _sink.submits, "drives": _sink.drives,
		"registered": state.registered_count(), "overlay_ticks": _stats_overlay_ticks}


func reset_stats() -> void:
	_stats_thinks = 0
	_stats_bot_thinks = 0
	_stats_us = 0
	_stats_ticks = 0
	_stats_overlay_ticks = 0


## S4 bytes: FORMAT, flags, reg counter, bots, rng state, then the length-prefixed AiState, TeamIntel and bot-brain blobs.
func serialize() -> PackedByteArray:
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.put_u8(FORMAT)
	b.put_u8((1 if _offline else 0) | (2 if _rung1 else 0))
	b.put_32(_reg_counter)
	_bots_t.write(b)
	var _e1: Error = b.put_data(_rng.state())
	var st: PackedByteArray = state.serialize()
	b.put_u32(st.size())
	var _e2: Error = b.put_data(st)
	var ib: PackedByteArray = _intel.serialize() if _intel != null else PackedByteArray()
	b.put_u32(ib.size())
	var _e3: Error = b.put_data(ib)
	var bb: PackedByteArray = _bot_brain.serialize() if _bot_brain != null else PackedByteArray()
	b.put_u32(bb.size())
	var _e4: Error = b.put_data(bb)
	var ab: PackedByteArray = _adj.serialize() if _adj != null else PackedByteArray()
	if not ab.is_empty():   # AI-29: absent while no slot has an Adjutant, so those bytes are unchanged
		b.put_u32(ab.size())
		var _e5: Error = b.put_data(ab)
	return b.data_array


## Restores `serialize` bytes (config such as periods and brains stays as constructed). Empty or bad bytes reset to empty.
func deserialize(bytes: PackedByteArray) -> void:
	for b: AiBatch in _batches:
		b.ids.clear()
		b.due.clear()
	if _intel != null:
		var _none: bool = _intel.deserialize(PackedByteArray())
	var _no_bot: bool = _bot_brain == null or _bot_brain.deserialize(PackedByteArray())
	var _no_adj: bool = _adj == null or _adj.deserialize(PackedByteArray())
	_bots_t.slot.clear()
	_bots_t.tier.clear()
	var _cleared: bool = state.deserialize(PackedByteArray())
	if bytes.size() < 6:
		return
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.data_array = bytes
	if b.get_u8() != FORMAT:
		return
	var flags: int = b.get_u8()
	_offline = (flags & 1) != 0
	_rung1 = (flags & 2) != 0
	_reg_counter = b.get_32()
	_bots_t.read(b)
	var pos: int = b.get_position()
	if pos + Rng.STATE_BYTES + 4 > bytes.size():
		return
	_rng = Rng.from_state(bytes.slice(pos, pos + Rng.STATE_BYTES))
	for br: AiBrain in _brains:
		if br != null:
			br.bind_rng(_rng)
	b.seek(pos + Rng.STATE_BYTES)
	var len_st: int = b.get_u32()
	pos = b.get_position()
	if not state.deserialize(bytes.slice(pos, pos + len_st)):
		return
	var intel_bytes: PackedByteArray = _tail(bytes, pos + len_st)
	var bot_bytes: PackedByteArray = _tail(bytes, pos + len_st + 4 + intel_bytes.size())
	var adj_bytes: PackedByteArray = _tail(bytes, pos + len_st + 8 + intel_bytes.size() + bot_bytes.size())
	if (_intel != null and not _intel.deserialize(intel_bytes)) or (_bot_brain != null and not _bot_brain.deserialize(bot_bytes)) \
			or (_adj != null and not _adj.deserialize(adj_bytes)):
		var _reset: bool = state.deserialize(PackedByteArray())   # a bad intel or bot-brain section refuses the whole blob
		return
	for s: int in state.capacity:
		if state.cls[s] != AiState.NO_CLASS:
			var _ok: bool = _batches[state.cls[s]].add(state.eid[s])
	_adopt = true


# The length-prefixed section at `at` (empty when absent or truncated).
static func _tail(bytes: PackedByteArray, at: int) -> PackedByteArray:
	if at + 4 > bytes.size():
		return PackedByteArray()
	var n: int = bytes.decode_u32(at)
	return bytes.slice(at + 4, at + 4 + n) if at + 4 + n <= bytes.size() else PackedByteArray()
