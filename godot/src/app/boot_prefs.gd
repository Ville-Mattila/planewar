class_name BootPrefs extends RefCounted
## The settings keys boot reads and writes (06 s8: `user://settings.cfg` is the source of truth; UX-28's SettingsModel
## owns the rest of the file and writes the same keys). Here: the first-run flag, the stored age band and the TA-31
## quality keys. Reads and writes go through `Saves.try_*`, so blocked storage (web private mode) keeps the values in
## memory for the session and `storage_ok` reads false (boot shows WARN_STORAGE).

const SECTION_BOOT: String = "boot"
const SECTION_GRAPHICS: String = "graphics"
const KEY_INTRO_DONE: String = "intro_done"
const KEY_AGE_BAND: String = "age_band"

var path: String
var storage_ok: bool = true
var _cfg: ConfigFile = ConfigFile.new()


func _init(p_path: String = "") -> void:
	path = p_path if not p_path.is_empty() else Fmt.param_str("settings_path")


## Reads the file; an absent or unreadable one leaves the defaults (first run). False = storage is blocked.
func load_file() -> bool:
	_cfg = ConfigFile.new()
	storage_ok = Saves.storage_available() and OS.is_userfs_persistent()   # web with IndexedDB blocked writes memory only (06 s9.1)
	var rd: Result = Saves.try_read_text(path)
	if rd.ok:
		var _e: Error = _cfg.parse(str(rd.value))
	return storage_ok


func is_first_run() -> bool:
	var done: Variant = _cfg.get_value(SECTION_BOOT, KEY_INTRO_DONE, false)
	return not (done is bool and done == true)


func age_band() -> StringName:
	return StringName(str(_cfg.get_value(SECTION_BOOT, KEY_AGE_BAND, "")))


## Records the age prompt result (band name only) and that the first-run intro was shown; persists.
func complete_intro(band: StringName) -> Error:
	_cfg.set_value(SECTION_BOOT, KEY_INTRO_DONE, true)
	_cfg.set_value(SECTION_BOOT, KEY_AGE_BAND, String(band))
	return save_file()


## `quality_tier` / `quality_auto_tier` as `QualityManager.apply_prefs` reads them.
func quality_prefs() -> Dictionary:
	var out: Dictionary = {}
	for key: String in [QualityManager.KEY_PREF, QualityManager.KEY_AUTO]:
		if _cfg.has_section_key(SECTION_GRAPHICS, key):
			out[key] = _cfg.get_value(SECTION_GRAPHICS, key)
	return out


func set_quality_prefs(prefs: Dictionary) -> Error:
	for key: String in [QualityManager.KEY_PREF, QualityManager.KEY_AUTO]:
		if prefs.has(key):
			_cfg.set_value(SECTION_GRAPHICS, key, str(prefs[key]))
	return save_file()


func save_file() -> Error:
	var dir: Result = Saves.try_make_dir(path.get_base_dir())
	var wr: Result = dir if not dir.ok else Saves.try_write_text(path, _cfg.encode_to_text())
	if wr.ok:
		return OK
	storage_ok = false
	return ERR_UNAVAILABLE if wr.error == Saves.ERR_UNAVAILABLE else ERR_CANT_CREATE
