class_name SettingsDefs extends RefCounted
## The setting table of 06 s8 (UX-28), read from res://content/ui/settings.json: tabs, keys, kinds, defaults, ranges,
## options, ranked locks and the settings.client blob names. Pure statics; `coerce` is the one validation point.

const PATH: String = "res://content/ui/settings.json"
const KIND_BOOL: StringName = &"bool"
const KIND_CHOICE: StringName = &"choice"
const KIND_RANGE: StringName = &"range"
const KIND_LAYOUT: StringName = &"layout"
const KIND_ACTION: StringName = &"action"

static var _data: Dictionary = {}
static var _by_key: Dictionary = {}


## Variant readers for JSON-shaped data (no `as` casts, so no unsafe-cast warnings).
static func num(v: Variant, fallback: float = 0.0) -> float:
	if v is float:
		var f: float = v
		return f
	if v is int:
		var i: int = v
		return float(i)
	return fallback


static func flag(v: Variant) -> bool:
	if v is bool:
		var b: bool = v
		return b
	return false


static func list(v: Variant) -> Array:
	var out: Array = []
	if v is Array:
		out = v
	return out


static func dict(v: Variant) -> Dictionary:
	var out: Dictionary = {}
	if v is Dictionary:
		out = v
	return out


static func _load() -> Dictionary:
	if _data.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
		var d: Dictionary = {}
		if parsed is Dictionary:
			d = parsed
		_data = d
		for e: Variant in list(d.get("entries", [])):
			if e is Dictionary:
				var ed: Dictionary = e
				_by_key[str(ed.get("key", ""))] = ed
	return _data


static func param_str(key: String) -> String:
	return str(_load().get(key, ""))


static func param_int(key: String) -> int:
	return int(num(_load().get(key, 0)))


static func tabs() -> Array[StringName]:
	var out: Array[StringName] = []
	for t: Variant in list(_load().get("tabs", [])):
		out.append(StringName(str(t)))
	return out


## Every key in file order (actions included).
static func all_keys() -> Array[StringName]:
	var _l: Dictionary = _load()
	var out: Array[StringName] = []
	for k: Variant in _by_key:
		out.append(StringName(str(k)))
	return out


static func keys_of(tab: StringName) -> Array[StringName]:
	var out: Array[StringName] = []
	for k: StringName in all_keys():
		if str(entry(k).get("tab", "")) == String(tab):
			out.append(k)
	return out


static func has(key: StringName) -> bool:
	var _l: Dictionary = _load()
	return _by_key.has(String(key))


static func entry(key: StringName) -> Dictionary:
	var _l: Dictionary = _load()
	var e: Variant = _by_key.get(String(key), {})
	return e if e is Dictionary else {}


static func kind(key: StringName) -> StringName:
	return StringName(str(entry(key).get("kind", "")))


## Holds a value (everything but `action` rows).
static func settable(key: StringName) -> bool:
	return has(key) and kind(key) != KIND_ACTION


static func default_of(key: StringName) -> Variant:
	var d: Variant = entry(key).get("default", null)
	if kind(key) == KIND_LAYOUT:
		return TouchLayout.sanitize(d)
	return d


static func options_of(key: StringName) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for o: Variant in list(entry(key).get("options", [])):
		var _n: bool = out.append(str(o))
	return out


## (min, max, step) of a range entry.
static func range_of(key: StringName) -> Vector3:
	var e: Dictionary = entry(key)
	return Vector3(_f(e, "min"), _f(e, "max"), _f(e, "step"))


static func _f(e: Dictionary, k: String) -> float:
	return num(e.get(k, 0.0))


static func is_ranked_locked(key: StringName) -> bool:
	return flag(entry(key).get("ranked_lock", false))


static func syncs(key: StringName) -> bool:
	return settable(key) and flag(entry(key).get("sync", true))


## The 04 s10.3 top-level field this key fills in the settings.client blob, or "".
static func blob_name(key: StringName) -> String:
	return str(entry(key).get("blob", ""))


## `value` made valid for `key`: bool as is, a choice must be one of the options, a range is clamped and snapped to
## its step, a layout is sanitised; anything else gives the default.
static func coerce(key: StringName, value: Variant) -> Variant:
	match kind(key):
		KIND_BOOL:
			return value if value is bool else default_of(key)
		KIND_CHOICE:
			var s: String = str(value)
			return s if options_of(key).has(s) else default_of(key)
		KIND_RANGE:
			if not (value is float or value is int):
				return default_of(key)
			var r: Vector3 = range_of(key)
			var x: float = clampf(num(value), r.x, r.y)
			if r.z > 0.0:
				var grain: float = roundf(100.0 / r.z)   # decimal grain of the step, so 0.05 steps do not accumulate float noise
				x = clampf(roundf((r.x + roundf((x - r.x) / r.z) * r.z) * grain) / grain, r.x, r.y)
			return x
		KIND_LAYOUT:
			return TouchLayout.sanitize(value)
	return default_of(key)
