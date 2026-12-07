class_name BusDucker
extends RefCounted
## Code ducking (07 s8.2): per-bus dB offsets ramped toward a target each `update`, applied as
## `base_db + offset_db` to `AudioServer`. One code path on every platform. Per-bus sliders set `base_db`.

const ATTACK_DB_PER_S: float = 120.0   ## tuning, not 07
const RELEASE_DB_PER_S: float = 24.0   ## tuning, not 07

var _base: Dictionary[StringName, float] = {}    ## slider / default dB
var _offset: Dictionary[StringName, float] = {}  ## current offset, <= 0
var _hold_bus: Dictionary[StringName, StringName] = {}  ## duck key -> ducked bus
var _hold_db: Dictionary[StringName, float] = {}        ## duck key -> depth (positive dB)
var _hold_left: Dictionary[StringName, float] = {}      ## duck key -> seconds remaining


func _init() -> void:
	for b: StringName in AudioBuses.NAMES:
		_base[b] = AudioBuses.default_db(b)
		_offset[b] = 0.0


func set_base_db(bus: StringName, db: float) -> void:
	_base[bus] = db


func base_db(bus: StringName) -> float:
	return _base[bus] if _base.has(bus) else 0.0


func offset_db(bus: StringName) -> float:
	return _offset[bus] if _offset.has(bus) else 0.0


func volume_db(bus: StringName) -> float:
	return base_db(bus) + offset_db(bus)


## Starts the ducks owed to a sound playing on `bus` (Alerts duck Music and SFX_World; SFX_Own ducks SFX_World).
func on_play(bus: StringName) -> void:
	if bus == AudioBuses.ALERTS:
		_hold_duck(&"alerts_music", AudioBuses.MUSIC, AudioBuses.ALERT_DUCK_MUSIC_DB, AudioBuses.ALERT_DUCK_S)
		_hold_duck(&"alerts_world", AudioBuses.SFX_WORLD, AudioBuses.ALERT_DUCK_WORLD_DB, AudioBuses.ALERT_DUCK_S)
	elif bus == AudioBuses.SFX_OWN:
		_hold_duck(&"own_world", AudioBuses.SFX_WORLD, AudioBuses.OWN_DUCK_WORLD_DB, AudioBuses.OWN_DUCK_HOLD_S)


func _hold_duck(key: StringName, bus: StringName, db: float, seconds: float) -> void:
	_hold_bus[key] = bus
	_hold_db[key] = db
	_hold_left[key] = seconds


func update(delta: float) -> void:
	var want: Dictionary[StringName, float] = {}
	for key: StringName in _hold_left.keys():
		var bus: StringName = _hold_bus[key]
		want[bus] = maxf(want[bus] if want.has(bus) else 0.0, _hold_db[key])
		_hold_left[key] -= delta
		if _hold_left[key] <= 0.0:
			var _e1: bool = _hold_left.erase(key)
			var _e2: bool = _hold_bus.erase(key)
			var _e3: bool = _hold_db.erase(key)
	for b: StringName in AudioBuses.NAMES:
		var target: float = -(want[b] if want.has(b) else 0.0)
		var cur: float = _offset[b]
		var rate: float = ATTACK_DB_PER_S if target < cur else RELEASE_DB_PER_S
		_offset[b] = move_toward(cur, target, rate * delta)


## Writes `volume_db` of every managed bus to the AudioServer (buses missing from the layout are skipped).
func apply() -> void:
	for b: StringName in AudioBuses.NAMES:
		var i: int = AudioServer.get_bus_index(b)
		if i >= 0:
			AudioServer.set_bus_volume_db(i, volume_db(b))
