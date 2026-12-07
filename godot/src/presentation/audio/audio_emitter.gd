class_name AudioEmitter
extends Node3D
## Pooled positional one-shots and loops (07 s8.2 voice management). A fixed pool of `AudioStreamPlayer3D` nodes
## (32 on web and mobile, 48 on PC) is created in `setup`; `request` never allocates nodes. When the pool is full the
## lowest-priority, farthest voice is stolen if it ranks below the request; priority 9 (Alerts) is never stolen.
## Per-def `cooldown_ms` and `max_instances` gate requests. Sounds with no loadable stream still occupy a voice for
## `FALLBACK_S` (headless tests, and builds before the SFX batch ships) so the accounting is identical.

const VOICES_PC: int = 48
const VOICES_LITE: int = 32
const NEVER_STOLEN_PRIORITY: int = 9
const FALLBACK_S: float = 1.0
const POSITIONAL_BUSES: Array[StringName] = [AudioBuses.SFX_WORLD, AudioBuses.SFX_OWN]
const JITTER_SEED: int = 25

var catalog: SfxCatalog = SfxCatalog.new()
var ducker: BusDucker = BusDucker.new()
var listener_pos: Vector3 = Vector3.ZERO
var stolen_total: int = 0
var rejected_total: int = 0

var _players: Array[AudioStreamPlayer3D] = []
var _voice_id: Array[StringName] = []
var _voice_prio: PackedInt32Array = PackedInt32Array()
var _voice_pos: PackedVector3Array = PackedVector3Array()
var _voice_end: PackedFloat64Array = PackedFloat64Array()  ## < 0: loop until `release`; 0: free
var _last_start: Dictionary[StringName, float] = {}  ## StringName -> float (clock of the last accepted request)
var _streams: Dictionary[String, Resource] = {}  ## path -> AudioStream (or null)
var _clock: float = 0.0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


## 48 on PC, 32 on web and mobile (07 s8.2).
static func default_voice_cap() -> int:
	if OS.has_feature("web") or OS.has_feature("mobile"):
		return VOICES_LITE
	return VOICES_PC


## Index of the voice to steal among `prio` / `pos` (entries with `active[i] == 0` are skipped): lowest priority,
## ties to the farthest from `from`; priority 9 is never chosen. -1 when none qualifies.
static func pick_victim(prio: PackedInt32Array, pos: PackedVector3Array, active: PackedInt32Array, from: Vector3) -> int:
	var best: int = -1
	var best_d: float = -1.0
	for i: int in prio.size():
		if active[i] == 0 or prio[i] >= NEVER_STOLEN_PRIORITY:
			continue
		var d: float = pos[i].distance_squared_to(from)
		if best < 0 or prio[i] < prio[best] or (prio[i] == prio[best] and d > best_d):
			best = i
			best_d = d
	return best


func setup(p_catalog: SfxCatalog, cap: int = -1) -> void:
	catalog = p_catalog
	var n: int = cap if cap > 0 else default_voice_cap()
	_rng.seed = JITTER_SEED
	for i: int in n:
		var p: AudioStreamPlayer3D = AudioStreamPlayer3D.new()
		p.name = "Voice%d" % i
		add_child(p)
		_players.append(p)
		_voice_id.append(&"")
	var _r1: int = _voice_prio.resize(n)
	var _r2: int = _voice_pos.resize(n)
	var _r3: int = _voice_end.resize(n)


func voice_cap() -> int:
	return _players.size()


func active_count() -> int:
	var n: int = 0
	for i: int in _players.size():
		if _is_active(i):
			n += 1
	return n


func active_of(id: StringName) -> int:
	var n: int = 0
	for i: int in _players.size():
		if _is_active(i) and _voice_id[i] == id:
			n += 1
	return n


## Starts `id` at `pos`; `priority` -1 uses the def's. Returns the voice index, or -1 when the id is unknown,
## on cooldown, at `max_instances`, or every voice outranks the request.
func request(id: StringName, pos: Vector3, priority: int = -1) -> int:
	var def: SfxDef = catalog.get_def(id)
	if def == null:
		return -1
	var prio: int = def.priority if priority < 0 else clampi(priority, SfxDef.PRIORITY_MIN, SfxDef.PRIORITY_MAX)
	if _on_cooldown(id, def) or active_of(id) >= def.max_instances:
		rejected_total += 1
		return -1
	var v: int = _free_voice()
	if v < 0:
		v = _steal_for(prio, pos)
	if v < 0:
		rejected_total += 1
		return -1
	_start(v, def, pos, prio)
	_last_start[id] = _clock
	return v


## Ends a looping voice (or any voice) early.
func release(voice: int) -> void:
	if voice >= 0 and voice < _players.size():
		_stop(voice)


func update(delta: float) -> void:
	_clock += delta
	for i: int in _players.size():
		if _voice_end[i] > 0.0 and _clock >= _voice_end[i]:
			_stop(i)
	ducker.update(delta)
	ducker.apply()


func _on_cooldown(id: StringName, def: SfxDef) -> bool:
	if not _last_start.has(id):
		return false
	var last: float = _last_start[id]
	return _clock - last < float(def.cooldown_ms) * 0.001


func _is_active(i: int) -> bool:
	return _voice_end[i] != 0.0


func _free_voice() -> int:
	for i: int in _players.size():
		if not _is_active(i):
			return i
	return -1


func _steal_for(prio: int, pos: Vector3) -> int:
	var active: PackedInt32Array = PackedInt32Array()
	var _r: int = active.resize(_players.size())
	for i: int in _players.size():
		active[i] = 1 if _is_active(i) else 0
	var v: int = pick_victim(_voice_prio, _voice_pos, active, listener_pos)
	if v < 0:
		return -1
	var ranks_below: bool = _voice_prio[v] < prio or (
			_voice_prio[v] == prio and _voice_pos[v].distance_squared_to(listener_pos) > pos.distance_squared_to(listener_pos))
	if not ranks_below:
		return -1
	_stop(v)
	stolen_total += 1
	return v


func _start(v: int, def: SfxDef, pos: Vector3, prio: int) -> void:
	var stream: AudioStream = _stream_for(def)
	var at: Vector3 = pos if POSITIONAL_BUSES.has(def.bus) else listener_pos
	_voice_id[v] = def.id
	_voice_prio[v] = prio
	_voice_pos[v] = at
	var length: float = stream.get_length() if stream != null else FALLBACK_S
	_voice_end[v] = -1.0 if def.loop else _clock + maxf(length, 0.001)
	ducker.on_play(def.bus)
	var p: AudioStreamPlayer3D = _players[v]
	p.stream = stream
	p.bus = def.bus
	p.position = at
	p.pitch_scale = 1.0 + _rng.randf_range(-def.pitch_jitter, def.pitch_jitter)
	if stream != null and p.is_inside_tree():
		p.play()


func _stop(v: int) -> void:
	_voice_end[v] = 0.0
	_voice_id[v] = &""
	_voice_prio[v] = 0
	var p: AudioStreamPlayer3D = _players[v]
	if p.playing:
		p.stop()


func _stream_for(def: SfxDef) -> AudioStream:
	if def.files.is_empty():
		return null
	var path: String = def.files[_rng.randi() % def.files.size()]
	if not _streams.has(path):
		var loaded: Resource = load(path) if ResourceLoader.exists(path) else null
		_streams[path] = loaded
	var res: Resource = _streams[path]
	return res as AudioStream
