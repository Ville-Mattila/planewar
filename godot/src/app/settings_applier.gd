class_name SettingsApplier extends RefCounted
## Applies the boot-time slice of the settings snapshot (06 s8, APP-01): text scale, the audio bus volumes, the fps cap
## and the game speed. `quality_tier` is not here: it goes through `QualityManager.apply_prefs` (SettingsModel.bind).
## Pure statics over the plain snapshot; a missing key leaves its target alone.

const MIN_DB: float = -80.0
const FPS_NONE: String = "none"
const SPEED_PERCENT: float = 100.0
## Setting key -> the buses its linear volume scales (on top of each bus's 07 s8.2 default dB).
const VOLUME_BUSES: Dictionary[String, Array] = {
	"vol_master": [AudioBuses.MASTER],
	"vol_music": [AudioBuses.MUSIC],
	"vol_sfx": [AudioBuses.SFX_WORLD, AudioBuses.SFX_OWN, AudioBuses.SFX_UI],
	"vol_voice": [AudioBuses.VOICE],
	"vol_alerts": [AudioBuses.ALERTS],
}


static func apply(prefs: Dictionary, win: Window) -> void:
	var _f: float = apply_text_scale(prefs, win)
	apply_audio(prefs)
	apply_fps(prefs)
	apply_game_speed(prefs)


static func apply_text_scale(prefs: Dictionary, win: Window) -> float:
	if win == null or not prefs.has("text_scale"):
		return 0.0
	return UiScale.apply(win, DisplayServer.screen_get_scale(), DisplayServer.is_touchscreen_available(), Def.num(prefs["text_scale"]))


static func volume_db(bus: StringName, linear: float) -> float:
	var base: float = 0.0 if bus == AudioBuses.MASTER else AudioBuses.default_db(bus)
	return MIN_DB if linear <= 0.0 else maxf(base + linear_to_db(linear), MIN_DB)


static func apply_audio(prefs: Dictionary) -> void:
	for key: String in VOLUME_BUSES:
		if not prefs.has(key):
			continue
		for bus: StringName in VOLUME_BUSES[key]:
			var i: int = AudioServer.get_bus_index(bus)
			if i >= 0:
				AudioServer.set_bus_volume_db(i, volume_db(bus, Def.num(prefs[key])))


## A number caps `Engine.max_fps` (never above the tier's own cap); "none" leaves the tier's cap.
static func apply_fps(prefs: Dictionary) -> void:
	var v: String = str(prefs.get("fps_cap", FPS_NONE))
	if v == FPS_NONE or not v.is_valid_int():
		return
	var cap: int = v.to_int()
	if Engine.max_fps == 0 or cap < Engine.max_fps:
		Engine.max_fps = cap


static func game_speed(prefs: Dictionary) -> float:
	var v: String = str(prefs.get("game_speed", "100"))
	return v.to_float() / SPEED_PERCENT if v.is_valid_float() else 1.0


static func apply_game_speed(prefs: Dictionary) -> void:
	if prefs.has("game_speed"):
		Engine.time_scale = game_speed(prefs)
