class_name StartKits extends RefCounted
## The C2-14 opening of a slot on a map's `start_slots` (04 s8 slot filling; NET-22): the Core at the slot's direction,
## the Refinery toward the slot's own Ore Field. The offline twin is `app/match_world_builder.gd` (server cannot use app).

const MAPS_ROOT: String = "res://content/maps/"


## Lays out `slot`'s kit; true when placed or the map has no start slot for it (test maps), false when it does not fit.
static func place(world: SimWorld, map_id: String, slot: int) -> bool:
	var path: String = MAPS_ROOT + map_id + "/features.json"
	if not FileAccess.file_exists(path):
		return true
	var feat: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not feat is Dictionary:
		return true
	var f: Dictionary = feat
	var start: Vector3 = _find(f.get("start_slots"), slot, "")
	if start == Vector3.ZERO:
		return true
	return world.spawn_start_kit(slot, start, _find(f.get("nodes"), slot, "ore_field"))


# The `dir` of the first entry of `list` owned by `slot` (and of `kind` when given); ZERO when none.
static func _find(list: Variant, slot: int, kind: String) -> Vector3:
	var entries: Array = list if list is Array else []
	for e: Variant in entries:
		if not e is Dictionary:
			continue
		var d: Dictionary = e
		var owner: int = roundi(float(str(d.get("slot", -1))))
		if owner != slot or (kind != "" and str(d.get("kind", "")) != kind):
			continue
		var a: Variant = d.get("dir")
		var l: Array = a if a is Array else []
		if l.size() >= 3:
			return Vector3(float(str(l[0])), float(str(l[1])), float(str(l[2]))).normalized()
	return Vector3.ZERO
