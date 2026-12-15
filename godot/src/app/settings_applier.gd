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


## `offline_match`: the game speed applies only inside an offline match (A11Y-15); every other entry runs at 1.0.
static func apply(prefs: Dictionary, win: Window, quality: QualityManager, offline_match: bool) -> void:
	var _f: float = apply_text_scale(prefs, win)
	apply_audio(prefs)
	apply_fps(prefs, quality)
	apply_game_speed(prefs, offline_match)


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


## The effective `Engine.max_fps`: the smaller of the user's cap and the tier's own cap (0 = uncapped). "none" or an
## unknown value leaves the tier's cap, so raising or removing the user cap takes effect and a downshift keeps it.
static func effective_fps(user_cap: String, tier_cap: int) -> int:
	if user_cap == FPS_NONE or not user_cap.is_valid_int() or user_cap.to_int() <= 0:
		return tier_cap
	var cap: int = user_cap.to_int()
	return cap if tier_cap == 0 else mini(cap, tier_cap)


## Recomputed on every settings write and on every tier change (`QualityManager.tier_changed`).
static func apply_fps(prefs: Dictionary, quality: QualityManager) -> void:
	if quality == null or quality.current == null:
		return
	var tier_cap: int = QualityApplier.max_fps_for(quality.current, quality.probe)
	Engine.max_fps = effective_fps(str(prefs.get("fps_cap", FPS_NONE)), tier_cap)


static func game_speed(prefs: Dictionary) -> float:
	var v: String = str(prefs.get("game_speed", "100"))
	return v.to_float() / SPEED_PERCENT if v.is_valid_float() else 1.0


## `Engine.time_scale` follows the setting inside an offline match and is 1.0 everywhere else (menus, online).
static func apply_game_speed(prefs: Dictionary, offline_match: bool) -> void:
	Engine.time_scale = game_speed(prefs) if offline_match else 1.0
