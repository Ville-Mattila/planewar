class_name AudioBuses
extends RefCounted
## Bus layout of 07 s8.2 (names, parents, default dB, ducking amounts). `build_layout` produces the layout saved as
## `res://default_bus_layout.tres`; a test compares the saved file to it. No bus effects are used (web Sample mode has
## none; ducking is volume tweens in `BusDucker` on every platform). The Master limiter of s8.2 is native-only and
## is added at runtime by `apply_native_limiter`.

const MASTER: StringName = &"Master"
const MUSIC: StringName = &"Music"
const SFX_WORLD: StringName = &"SFX_World"
const SFX_OWN: StringName = &"SFX_Own"
const SFX_UI: StringName = &"SFX_UI"
const ALERTS: StringName = &"Alerts"
const AMBIENCE: StringName = &"Ambience"
const VOICE: StringName = &"Voice"

## Child buses in layout order (index 1..7 under Master).
const NAMES: Array[StringName] = [MUSIC, SFX_WORLD, SFX_OWN, SFX_UI, ALERTS, AMBIENCE, VOICE]
const DEFAULT_DB: PackedFloat32Array = [-8.0, -4.0, -3.0, -6.0, -2.0, -14.0, -4.0]

const LIMITER_CEILING_DB: float = -1.0

## Ducking (07 s8.2): while Alerts play, Music -6 dB and SFX_World -3 dB for 1.2 s; SFX_Own firing ducks SFX_World 3 dB.
const ALERT_DUCK_MUSIC_DB: float = 6.0
const ALERT_DUCK_WORLD_DB: float = 3.0
const ALERT_DUCK_S: float = 1.2
const OWN_DUCK_WORLD_DB: float = 3.0
const OWN_DUCK_HOLD_S: float = 0.25  ## tuning, not 07


static func default_db(bus: StringName) -> float:
	var i: int = NAMES.find(bus)
	if i < 0:
		return 0.0
	return DEFAULT_DB[i]


static func build_layout() -> AudioBusLayout:
	var l: AudioBusLayout = AudioBusLayout.new()
	var layout_names: Array[StringName] = [MASTER]
	layout_names.append_array(NAMES)
	var layout_db: Array[float] = [0.0]
	for v: float in DEFAULT_DB:
		layout_db.append(v)
	for i: int in layout_names.size():
		var prop: String = "bus/%d/" % i
		l.set(prop + "name", layout_names[i])
		l.set(prop + "volume_db", layout_db[i])
		l.set(prop + "send", &"" if i == 0 else MASTER)
		l.set(prop + "solo", false)
		l.set(prop + "mute", false)
		l.set(prop + "bypass_fx", false)
	return l


## Native-only Master limiter at -1 dB (07 s8.2); not called on web (no effects in Sample mode).
static func apply_native_limiter() -> void:
	if OS.has_feature("web"):
		return
	var lim: AudioEffectHardLimiter = AudioEffectHardLimiter.new()
	lim.ceiling_db = LIMITER_CEILING_DB
	AudioServer.add_bus_effect(0, lim)
