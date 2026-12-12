class_name StartRefineries extends RefCounted
## The Start Refinery points a map bakes (ART-29, R0 A-79 (2)): the `start_refinery` nodes of `<map_dir>/features.json`,
## one per start slot, where the recipe's `start_refinery` slot feature (bearing and distance from the Core, 02 s9.2)
## put it. `EconomyHub.spawn_start_kit` stands the Refinery there when the Core it lays out is the baked start slot's;
## otherwise it keeps its `start_refinery_dist_m` rule toward Home Field A. Load-time only; no state, not on the tick path.

const MATCH_M: float = 8.0   ## the passed Core centre must be within this of the baked start slot (metres; under one build cell)

var _slot: PackedInt32Array = PackedInt32Array()
var _core: PackedVector3Array = PackedVector3Array()   ## the start slot's Core direction
var _dir: PackedVector3Array = PackedVector3Array()    ## the baked Refinery direction


## Replaces the table with the map's baked Start Refineries; returns how many, -1 when `features.json` is unreadable.
func load_map_dir(map_dir: String) -> int:
	clear()
	var f: FileAccess = FileAccess.open(map_dir + "/features.json", FileAccess.READ)
	if f == null:
		return -1
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if not (parsed is Dictionary):
		return -1
	var d: Dictionary = parsed
	var starts: Dictionary = {}
	for item: Variant in d.get("start_slots", []):
		var s: Dictionary = item if item is Dictionary else {}
		starts[roundi(Def.num(s.get("slot", -1)))] = _vec(s.get("dir", []))
	for item: Variant in d.get("nodes", []):
		var n: Dictionary = item if item is Dictionary else {}
		var k: int = roundi(Def.num(n.get("slot", -1)))
		if n.get("kind", "") != "start_refinery" or not starts.has(k):
			continue
		var core: Vector3 = starts[k]
		var _a: bool = _slot.push_back(k)
		var _b: bool = _core.push_back(core)
		var _c: bool = _dir.push_back(_vec(n.get("dir", [])).normalized())
	return _slot.size()


func clear() -> void:
	_slot.clear()
	_core.clear()
	_dir.clear()


## The baked Refinery direction of start `slot` when `centre` is that slot's Core, else `Vector3.ZERO`.
func dir_for(slot: int, centre: Vector3) -> Vector3:
	var i: int = _slot.find(slot)
	var reach: float = MATCH_M / Sphere.PLANET_RADIUS
	if i < 0 or centre.normalized().distance_squared_to(_core[i].normalized()) > reach * reach:
		return Vector3.ZERO
	return _dir[i]


static func _vec(v: Variant) -> Vector3:
	var a: Array = v if v is Array else []
	return Vector3(Def.num(a[0]), Def.num(a[1]), Def.num(a[2])) if a.size() == 3 else Vector3.ZERO
