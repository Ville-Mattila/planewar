class_name SettingsPrefs extends RefCounted
## The plain preference snapshot the other lanes read (06 s2.3: input code gets a snapshot, never the model).
## `AssistProfile.build_tuned` keys: tier (0 raw .. 2 full), steer (0 direct .. 2 mouse_aim), auto_level, auto_dock,
## auto_throttle, cruise, bomb_release (bool), invert_pitch; `QualityManager.apply_prefs` key: quality_tier. Other keys pass
## through under their setting name. "auto" choices and "auto" tri-states are omitted so the input class default stands.
## While a match is ranked the ranked-locked keys are omitted (the tier rules of 06 s3.6 apply).

const KEY_TIER: String = "tier"
const AUTO: String = "auto"
const ON: String = "on"


static func build(values: Dictionary, ranked: bool) -> Dictionary:
	var out: Dictionary = {}
	for k: StringName in SettingsDefs.all_keys():
		if not SettingsDefs.settable(k) or (ranked and SettingsDefs.is_ranked_locked(k)):
			continue
		var v: Variant = values.get(k, SettingsDefs.default_of(k))
		if k == &"assist_tier":
			_index_pref(out, KEY_TIER, k, v)
		elif k == &"steer":
			_index_pref(out, "steer", k, v)
		elif SettingsDefs.kind(k) == SettingsDefs.KIND_CHOICE and SettingsDefs.options_of(k) == PackedStringArray(["auto", "on", "off"]):
			if str(v) != AUTO:
				out[String(k)] = str(v) == ON
		else:
			out[String(k)] = v
	return out


## "auto" is omitted; the other options map to their index minus the leading "auto" (0, 1, 2).
static func _index_pref(out: Dictionary, pref: String, key: StringName, v: Variant) -> void:
	var i: int = SettingsDefs.options_of(key).find(str(v))
	if i > 0:
		out[pref] = i - 1
