class_name StaticParams extends RefCounted
## Numbers and id lists of the static screens (06 s8, UX-25) from res://content/ui/static_screens.json.

const PARAMS_PATH: String = "res://content/ui/static_screens.json"

static var _params: Dictionary = {}
static var _loaded: bool = false


static func param(key: String) -> float:
	_load()
	var v: Variant = _params.get(key, 0.0)
	return v if v is float or v is int else 0.0


## A string value of the file (default_difficulty); empty when the key is missing.
static func text(key: String) -> String:
	_load()
	var v: Variant = _params.get(key, "")
	return v if v is String else ""


## An id list from the file (assist_ids, mission_ids); empty when the key is missing.
static func id_list(key: String) -> PackedStringArray:
	_load()
	var out: PackedStringArray = PackedStringArray()
	var raw: Variant = _params.get(key, [])
	if raw is Array:
		var arr: Array = raw
		for x: Variant in arr:
			var _a: bool = out.append(str(x))
	return out


## Typed readers for Variant dictionaries (args, parsed entries); a missing or mistyped value reads as `fallback`.
static func int_of(d: Dictionary, key: String, fallback: int) -> int:
	var v: Variant = d.get(key, fallback)
	if v is int:
		var n: int = v
		return n
	if v is float:
		var f: float = v
		return int(f)
	return fallback


static func bool_of(d: Dictionary, key: String, fallback: bool) -> bool:
	var v: Variant = d.get(key, fallback)
	if v is bool:
		var b: bool = v
		return b
	return fallback


static func _load() -> void:
	if _loaded:
		return
	_loaded = true
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PARAMS_PATH))
	if parsed is Dictionary:
		_params = parsed
