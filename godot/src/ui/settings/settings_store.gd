class_name SettingsStore extends RefCounted
## Settings values with persistence (06 s8, UX-28): every setting of content/ui/settings.json, validated on write and
## saved on change to `user://settings/settings.cfg` (the local file is the source of truth, R0 C2-36). Ranked-locked
## settings refuse writes while `ranked` is set. `app` extends it as SettingsModel with sync and the apply hooks.
## State is the 06 s8 Settings state: CLEAN until the first change, APPLIED once saved, DIRTY while a change could not be written.

signal changed(key: StringName)

enum State { CLEAN, DIRTY, APPLIED }

const REASON_RANKED: StringName = &"ui.settings.locked_ranked"
const SECTION: String = "settings"
const META: String = "meta"

var path: String = ""
var ranked: bool = false
var state: State = State.CLEAN
var updated_at: int = 0
var blocked: Dictionary[StringName, StringName] = {}   ## key -> locale key of why this player cannot change it
## Test seam: Callable() -> int, unix seconds.
var clock: Callable = Callable()

var _values: Dictionary = {}


## `p_path` overrides the settings file (tests); empty reads it from settings.json.
func _init(p_path: String = "") -> void:
	path = p_path if p_path != "" else SettingsDefs.param_str("path")
	reset_all(false)


func now() -> int:
	return int(SettingsDefs.num(clock.call())) if clock.is_valid() else int(Time.get_unix_time_from_system())


func get_value(key: StringName) -> Variant:
	return _values.get(key, SettingsDefs.default_of(key))


func get_bool(key: StringName) -> bool:
	return SettingsDefs.flag(get_value(key))


func get_float(key: StringName) -> float:
	return SettingsDefs.num(get_value(key))


func get_str(key: StringName) -> String:
	return str(get_value(key))


func values() -> Dictionary:
	return _values.duplicate(true)


func is_locked(key: StringName) -> bool:
	return blocked.has(key) or (ranked and SettingsDefs.is_ranked_locked(key))


## Locale key of the reason `key` is disabled, or &"" when it is editable.
func lock_reason(key: StringName) -> StringName:
	return blocked.get(key, REASON_RANKED) if is_locked(key) else &""


## Disables `key` for this player with the given reason; an empty reason lifts it.
func set_blocked(key: StringName, reason: StringName) -> void:
	if reason.is_empty():
		var _e: bool = blocked.erase(key)
	else:
		blocked[key] = reason


## Writes a validated value, saves and emits `changed`. False when the key is unknown, an action row or locked.
func set_value(key: StringName, value: Variant) -> bool:
	if not SettingsDefs.settable(key) or is_locked(key):
		return false
	var v: Variant = SettingsDefs.coerce(key, value)
	if _values.has(key) and _values[key] == v:
		return true
	_values[key] = v
	updated_at = now()
	_persist()
	changed.emit(key)
	return true


## Restores the defaults of one tab (locked keys keep their value); saves once.
func reset_tab(tab: StringName) -> void:
	var hit: Array[StringName] = []
	for k: StringName in SettingsDefs.keys_of(tab):
		if SettingsDefs.settable(k) and not is_locked(k):
			_values[k] = SettingsDefs.default_of(k)
			hit.append(k)
	if not hit.is_empty():
		updated_at = now()
		_persist()
		for k: StringName in hit:
			changed.emit(k)


## In-memory defaults; `persist` also writes them.
func reset_all(persist: bool = true) -> void:
	_values.clear()
	for k: StringName in SettingsDefs.all_keys():
		if SettingsDefs.settable(k):
			_values[k] = SettingsDefs.default_of(k)
	if persist:
		updated_at = now()
		_persist()


## Plain preference snapshot for input, camera, quality and audio (see SettingsPrefs).
func snapshot() -> Dictionary:
	return SettingsPrefs.build(_values, ranked)


## Replaces every value with the validated `p_values` (missing keys take defaults) and stamps `at`; used by the
## sync pull and by `load_file`. Saves unless `persist` is false.
func replace(p_values: Dictionary, at: int, persist: bool = true) -> void:
	var hit: Array[StringName] = []
	for k: StringName in SettingsDefs.all_keys():
		if not SettingsDefs.settable(k):
			continue
		var v: Variant = SettingsDefs.coerce(k, p_values[String(k)]) if p_values.has(String(k)) else SettingsDefs.default_of(k)
		if not _values.has(k) or _values[k] != v:
			_values[k] = v
			hit.append(k)
	updated_at = at
	if persist:
		_persist()
	for k: StringName in hit:
		changed.emit(k)


func save() -> Error:
	var cfg: ConfigFile = ConfigFile.new()
	cfg.set_value(META, "version", SettingsDefs.param_int("file_version"))
	cfg.set_value(META, "updated_at", updated_at)
	for k: StringName in _values:
		cfg.set_value(SECTION, String(k), _values[k])
	var dir: Result = Saves.try_make_dir(path.get_base_dir())
	if not dir.ok:
		return dir.error as Error
	var w: Result = Saves.try_write_text(path, cfg.encode_to_text())
	return OK if w.ok else w.error as Error


## Loads the file over the defaults. OK, ERR_FILE_NOT_FOUND (defaults kept), or the read / parse error; a file from a
## newer format is ignored (ERR_FILE_UNRECOGNIZED).
func load_file() -> Error:
	var r: Result = Saves.try_read_text(path)
	if not r.ok:
		return ERR_FILE_NOT_FOUND if r.error == ERR_FILE_NOT_FOUND or r.error == ERR_FILE_BAD_PATH else r.error as Error
	var cfg: ConfigFile = ConfigFile.new()
	var err: Error = cfg.parse(str(r.value))
	if err != OK:
		return err
	if int(SettingsDefs.num(cfg.get_value(META, "version", 0))) > SettingsDefs.param_int("file_version"):
		return ERR_FILE_UNRECOGNIZED
	var loaded: Dictionary = {}
	for key: String in cfg.get_section_keys(SECTION) if cfg.has_section(SECTION) else PackedStringArray():
		loaded[key] = cfg.get_value(SECTION, key)
	replace(loaded, int(SettingsDefs.num(cfg.get_value(META, "updated_at", 0))), false)
	state = State.CLEAN
	return OK


func _persist() -> void:
	state = State.APPLIED if save() == OK else State.DIRTY
