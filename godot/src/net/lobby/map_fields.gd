class_name MapFields extends RefCounted
## The Ore Field capacities of a loaded map (NET-46, NET-39): TEAM_DETAIL carries a field's remaining Ore as a fraction,
## so the client needs each field's `capacity` from the map's `features.json`, in file order (the sim's OreFields index).
## Static; reads the public map data every player has.

const MAPS_ROOT: String = "res://content/maps/"


## Capacities of the `ore_field` nodes of `map_id`; empty when the map has no readable features.json.
static func capacities(map_id: String) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	if map_id.is_empty() or not map_id.is_valid_filename():
		return out
	var f: FileAccess = FileAccess.open(MAPS_ROOT + map_id + "/features.json", FileAccess.READ)
	if f == null:
		return out
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if not parsed is Dictionary:
		return out
	var d: Dictionary = parsed
	var nodes: Variant = d.get("nodes")
	if not nodes is Array:
		return out
	var list: Array = nodes
	for item: Variant in list:
		if not item is Dictionary:
			continue
		var n: Dictionary = item
		if str(n.get("kind", "")) != "ore_field" or not n.get("dir") is Array:
			continue
		var dir: Array = n.get("dir")
		if dir.size() != 3:
			continue
		var cap: Variant = n.get("capacity", 0)
		var _a: bool = out.push_back(roundi(float(str(cap))))
	return out
