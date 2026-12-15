class_name AlertDefs extends RefCounted
## Table view of content/ui/alerts.json (docs/06 s7.4, A11Y-11): priority, lane, jump target, sound and locale id per
## `AlertKind`. Every ordinal 0-31 must be mapped; `unmapped()` is the runtime twin of the validate_content check.

const PATH: String = "res://content/ui/alerts.json"

static var _rows: Dictionary = {}   ## kind (int) -> Dictionary entry


static func _load() -> void:
	if not _rows.is_empty():
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if not parsed is Dictionary:
		push_error("AlertDefs: %s missing or invalid" % PATH)
		return
	var root: Dictionary = parsed
	var list: Variant = root.get("alerts", [])
	if not list is Array:
		return
	var arr: Array = list
	for e: Variant in arr:
		if e is Dictionary:
			var row: Dictionary = e
			var k: Variant = row.get("kind", -1)
			if k is float:
				var kf: float = k
				_rows[roundi(kf)] = row


static func count() -> int:
	_load()
	return _rows.size()


static func has(kind: int) -> bool:
	_load()
	return _rows.has(kind)


static func _field(kind: int, key: String) -> Variant:
	_load()
	var row: Variant = _rows.get(kind, null)
	if row is Dictionary:
		var d: Dictionary = row
		return d.get(key, null)
	return null


static func _str(kind: int, key: String) -> String:
	var v: Variant = _field(kind, key)
	return v if v is String else ""


## 0 (P0) .. 3; 3 for an unmapped kind.
static func priority(kind: int) -> int:
	var v: Variant = _field(kind, "priority")
	if v is float:
		var pf: float = v
		return roundi(pf)
	return 3


## banner, alerts or Adjutant (the chatter lane is fed by `AlertFeed.push_chatter`); alerts for an unmapped kind.
static func lane(kind: int) -> StringName:
	var l: String = _str(kind, "lane")
	return StringName(l) if l != "" else &"alerts"


static func jump(kind: int) -> String:
	return _str(kind, "jump")


static func sound(kind: int) -> StringName:
	return StringName(_str(kind, "sound"))


## Locale key `alert.<name lower>`.
static func text_id(kind: int) -> StringName:
	return StringName(_str(kind, "id"))


## AlertKind ordinals without a row (must be empty).
static func unmapped() -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for k: int in AlertKind.Kind.size():
		if not has(k):
			var _r: bool = out.append(k)
	return out
