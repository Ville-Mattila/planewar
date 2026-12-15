class_name SettingsModel extends SettingsStore
## The settings source of truth (06 s8, R0 C2-36, UX-28). The local file `user://settings/settings.cfg` is truth
## (SettingsStore); a signed-in client mirrors it into the `settings.client` blob (04 s10.3) on every change and pulls on
## sign-in, last-write-wins by `updated_at`; guests never sync. The host (APP-01 / net) sends `push_requested` through
## the `settings_put` RPC and feeds `pull` with the stored blob. `apply_all` hands the snapshot to the lanes that read it.

signal push_requested(blob: Dictionary)

var signed_in: bool = false
## The 04 s10.3 cap for settings.client; a test seam like `clock`.
var max_blob_bytes: int = SettingsDefs.param_int("max_blob_bytes")

var _quality: QualityManager
var _match: MatchController
var _muted: bool = false


func _init(p_path: String = "") -> void:
	super(p_path)
	var _c: int = changed.connect(_on_changed)


## Sign in or out. Signing in pushes nothing by itself; the host calls `pull` with the stored blob (or an empty one).
func set_signed_in(on: bool) -> void:
	signed_in = on


func sync_enabled() -> bool:
	return signed_in


## The settings.client blob: `updated_at`, the 04 s10.3 top-level fields, and one sub-dictionary per tab for the rest.
## Device-local settings (`sync` false in settings.json) are left out. Over `max_blob_bytes` it returns an empty
## Dictionary (never push; the local file stays the truth).
func to_blob() -> Dictionary:
	var full: Dictionary = _blob()
	return full if JSON.stringify(full).to_utf8_buffer().size() <= max_blob_bytes else {}


func _blob() -> Dictionary:
	var out: Dictionary = {"updated_at": updated_at}
	for k: StringName in SettingsDefs.all_keys():
		if not SettingsDefs.syncs(k):
			continue
		var top: String = SettingsDefs.blob_name(k)
		if top != "":
			out[top] = get_value(k)
		else:
			var tab: String = str(SettingsDefs.entry(k).get("tab", ""))
			var sub: Dictionary = SettingsDefs.dict(out.get(tab, {}))
			sub[String(k)] = get_value(k)
			out[tab] = sub
	return out


func blob_bytes() -> int:
	return JSON.stringify(_blob()).to_utf8_buffer().size()


## Merges a stored blob last-write-wins: a newer remote replaces the synced values (device-local ones stay), an older
## one is answered with a push of the local blob. Guests ignore it. True when the remote won.
func pull(remote: Dictionary) -> bool:
	if not sync_enabled():
		return false
	if JSON.stringify(remote).to_utf8_buffer().size() > max_blob_bytes:
		return false   # oversized remote: ignored, local stays
	var at: int = int(SettingsDefs.num(remote.get("updated_at", 0)))
	if at <= updated_at:
		if updated_at > at and not to_blob().is_empty():
			push_requested.emit(to_blob())
		return false
	var flat: Dictionary = values()
	for k: StringName in SettingsDefs.all_keys():
		if not SettingsDefs.syncs(k):
			continue
		var top: String = SettingsDefs.blob_name(k)
		if top != "":
			if remote.has(top):
				flat[String(k)] = remote[top]
		else:
			var sub: Dictionary = SettingsDefs.dict(remote.get(str(SettingsDefs.entry(k).get("tab", "")), {}))
			if sub.has(String(k)):
				flat[String(k)] = sub[String(k)]
	_muted = true
	replace(flat, at)
	_muted = false
	return true


## Hooks the lanes that consume the snapshot: QualityManager (quality_tier) and the match's assist profile; re-applied
## on every change. Either may be null.
func bind(quality: QualityManager, match_ctl: MatchController) -> void:
	_quality = quality
	_match = match_ctl
	apply_all()


func apply_all() -> void:
	var prefs: Dictionary = snapshot()
	if _quality != null:
		_quality.apply_prefs(prefs)
	if _match != null:
		_match.apply_settings(prefs)
	apply_locale()


## Switches the UI language to the `locale` setting ("auto" follows the OS) and keeps the boot-time override in step.
func apply_locale() -> void:
	var code: String = get_str(&"locale")
	var _e: Error = LocaleSelect.save_override(Fmt.param_str("settings_path"), code)
	var _a: String = LocaleSelect.apply(LocaleSelect.resolve(OS.get_locale(), code))


func _on_changed(key: StringName) -> void:
	if _quality != null and key == &"quality_tier":   # apply_prefs clears the session downshift cap (TA-31)
		_quality.apply_prefs(snapshot())
	if _match != null:
		_match.apply_settings(snapshot())
	if key == &"locale":
		apply_locale()
	if sync_enabled() and not _muted and not to_blob().is_empty():
		push_requested.emit(to_blob())
