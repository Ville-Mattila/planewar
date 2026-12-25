class_name MissionPlaces extends RefCounted
## Resolves the `place` of every `entities` entry of a mission (02 s16.3, R0 B.41 A-195 (2), A-196 (2); GD-64) to a direction from
## the planet centre, a facing and a height. Pure: the mission, the map's baked `features.json` (as parsed) and one kit distance
## in, `core` math only; the caller supplies the terrain height for world positions. Same inputs, same result, so a load
## computes it again instead of saving it.

const _KIT_CORE: String = "core"

var errors: PackedStringArray = PackedStringArray()   ## one line per entry whose place does not resolve (unknown feature or start slot)

var _dirs: PackedVector3Array = PackedVector3Array()      ## per entry: unit direction, ZERO unresolved
var _facings: PackedVector3Array = PackedVector3Array()   ## per entry: unit tangent
var _alts: PackedFloat64Array = PackedFloat64Array()
var _tags: Array[StringName] = []                         ## per entry, &"" none
var _features: Dictionary = {}                            ## StringName -> unit direction, every id of the map
var _starts: Dictionary = {}                              ## slot -> unit direction of its Core site
var _fields: Dictionary = {}                              ## slot -> unit direction of its first Ore Field (Home Field A)
var _kit_adjacent_m: float = 0.0


## `kit_adjacent_m` = `EconomyDef.start_adjacent_dist_m`: where the start kit stands the Shipyard beside the Core (02 s8.1).
func _init(mission: MissionDef, map_features: Dictionary, kit_adjacent_m: float) -> void:
	_kit_adjacent_m = kit_adjacent_m
	_read_map(map_features)
	for i: int in mission.entities.size():
		var e: Dictionary = mission.entities[i]
		_tags.append(StringName(str(e.get("tag", ""))))
		_resolve(i, e)


func size() -> int:
	return _dirs.size()


func tag(i: int) -> StringName:
	return _tags[i]


## Unit direction of entry `i`; ZERO when it did not resolve. A docked ship: its pad's.
func dir(i: int) -> Vector3:
	return _dirs[i]


## Unit tangent of `facing_deg` at entry `i` (0 = north, 90 = east).
func facing(i: int) -> Vector3:
	return _facings[i]


## `alt_m` of entry `i`, 0.0 when it has none.
func alt_m(i: int) -> float:
	return _alts[i]


## What `MissionRuntime.set_features` takes: every map feature on the ground and every tag at its place, `alt_m` up, as world
## positions. `height_at` (direction -> metres over the datum) is the match's `Terrain.height_at`.
func positions(height_at: Callable) -> Dictionary:
	var out: Dictionary = {}
	for id: StringName in _features:
		var d: Vector3 = _features[id]
		out[id] = _point(d, 0.0, height_at)
	for i: int in _dirs.size():
		if _tags[i] != &"" and _dirs[i] != Vector3.ZERO:
			out[_tags[i]] = _point(_dirs[i], _alts[i], height_at)
	return out


## `from` (unit) moved `metres` along the great circle that leaves it at `bearing_deg` clockwise from north (`Sphere.bearing`).
static func offset(from: Vector3, bearing_deg: float, metres: float) -> Vector3:
	var a: float = metres / Sphere.PLANET_RADIUS
	return (from * cos(a) + tangent(from, bearing_deg) * sin(a)).normalized()


static func tangent(at: Vector3, bearing_deg: float) -> Vector3:
	var f: Basis = Sphere.tangent_frame(at)
	var b: float = deg_to_rad(bearing_deg)
	return f.y * cos(b) + f.x * sin(b)


static func _point(d: Vector3, alt: float, height_at: Callable) -> Vector3:
	var h: float = height_at.call(d)
	return d * (Sphere.PLANET_RADIUS + h + alt)


func _read_map(map_features: Dictionary) -> void:
	for key: String in ["nodes", "named_features"]:
		for n: Dictionary in _dicts(map_features.get(key)):
			var id: StringName = StringName(str(n.get("id", "")))
			var d: Vector3 = _vec(n.get("dir"))
			if id == &"" or d == Vector3.ZERO:
				continue
			_features[id] = d
			var slot: int = roundi(Def.num(n.get("slot", -1)))
			if str(n.get("kind", "")) == "ore_field" and not _fields.has(slot):
				_fields[slot] = d
	for s: Dictionary in _dicts(map_features.get("start_slots")):
		_starts[roundi(Def.num(s.get("slot", -1)))] = _vec(s.get("dir"))


func _resolve(i: int, e: Dictionary) -> void:
	var p: Dictionary = e.get("place", {})
	var d: Vector3 = _anchor(e, p)
	if d == Vector3.ZERO:
		var _a: bool = errors.append("entities[%d]: place %s does not resolve on this map" % [i, str(p)])
	elif p.has("distance_m"):
		d = offset(d, Def.num(p.get("bearing_deg")), Def.num(p["distance_m"]))
	var _b: bool = _dirs.push_back(d)
	var _c: bool = _facings.push_back(tangent(d, Def.num(p.get("facing_deg", 0.0))) if d != Vector3.ZERO else Vector3.ZERO)
	var _d: bool = _alts.push_back(Def.num(p.get("alt_m", 0.0)))


func _anchor(e: Dictionary, p: Dictionary) -> Vector3:
	if p.has("lat"):
		return Sphere.from_lat_lon(deg_to_rad(Def.num(p["lat"])), deg_to_rad(Def.num(p.get("lon"))), 1.0)
	if p.has("feature"):
		return _features.get(StringName(str(p["feature"])), Vector3.ZERO)
	if p.has("slot"):
		return _starts.get(roundi(Def.num(p["slot"])), Vector3.ZERO)
	var dock: String = str(p.get("dock", ""))
	if dock.begins_with(MissionEntities.DOCK_TAG):
		var at: int = _tags.find(StringName(dock.trim_prefix(MissionEntities.DOCK_TAG)))
		return _dirs[at] if at >= 0 and at < _dirs.size() else Vector3.ZERO
	return _kit_site(dock, roundi(Def.num(e.get("slot"))))


# The kit's Core stands on the start slot, its Shipyard `kit_adjacent_m` to the side, `n x (toward Home Field A)`, as
# `EconomyHub.spawn_start_kit` lays them out (to within the build cell the structure snaps to).
func _kit_site(def: String, slot: int) -> Vector3:
	var n: Vector3 = _starts.get(slot, Vector3.ZERO)
	if def == _KIT_CORE or n == Vector3.ZERO:
		return n
	var toward: Vector3 = _fields.get(slot, Vector3.ZERO)
	var side: Vector3 = n.cross((toward - n * toward.dot(n)).normalized())
	var a: float = _kit_adjacent_m / Sphere.PLANET_RADIUS
	return (n * cos(a) + side * sin(a)).normalized()


static func _dicts(v: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if typeof(v) == TYPE_ARRAY:
		var list: Array = v
		for item: Variant in list:
			if typeof(item) == TYPE_DICTIONARY:
				out.append(item)
	return out


static func _vec(v: Variant) -> Vector3:
	if typeof(v) != TYPE_ARRAY:
		return Vector3.ZERO
	var a: Array = v
	return Vector3.ZERO if a.size() != 3 else Vector3(Def.num(a[0]), Def.num(a[1]), Def.num(a[2])).normalized()
