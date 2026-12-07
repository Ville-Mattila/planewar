class_name SfxCatalog
extends RefCounted
## Loader for `content/defs/sfx.json` (07 s8.1: `{"sfx": [row, ...]}`, hash-excluded). A missing file gives an empty
## catalog (sound ids resolve to nothing, so the runtime stays silent rather than failing); malformed rows are dropped.

const PATH: String = "res://content/defs/sfx.json"

var defs: Dictionary[StringName, SfxDef] = {}


static func load_file(path: String = PATH) -> SfxCatalog:
	if not FileAccess.file_exists(path):
		return SfxCatalog.new()
	return from_variant(JSON.parse_string(FileAccess.get_file_as_string(path)))


static func from_variant(parsed: Variant) -> SfxCatalog:
	var c: SfxCatalog = SfxCatalog.new()
	if not (parsed is Dictionary):
		return c
	var d: Dictionary = parsed
	var rows: Variant = d.get("sfx", [])
	if not (rows is Array):
		return c
	for r: Variant in rows:
		if r is Dictionary:
			var row: Dictionary = r
			var s: SfxDef = SfxDef.from_dict(row)
			if s != null:
				c.defs[s.id] = s
	return c


func has(id: StringName) -> bool:
	return defs.has(id)


func get_def(id: StringName) -> SfxDef:
	return defs[id] if defs.has(id) else null


func size() -> int:
	return defs.size()
