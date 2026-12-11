class_name DevMatchPick extends RefCounted
## UX-66: entity lookups of the dev match keys (static, read the SimView only): the entity under a camera ray and the
## nearest own unit of a def.

const RAY_RANGE_M: float = 40000.0
const PICK_SLACK: float = 1.5          ## ray miss distance allowed, in entity radii
const MIN_PICK_M: float = 12.0         ## smallest pick radius (a far Dart is a few pixels)
const GROUND_SEARCH_M: float = 400.0   ## ground units and structures are searched around the ray's planet hit


## Closest ship, ground unit or structure to the ray (origin, unit dir); 0 when none is within its pick radius.
static func under_ray(view: SimView, origin: Vector3, dir: Vector3) -> int:
	var cand: PackedInt32Array = view.ships().duplicate()
	var hit: Vector3 = _planet_hit(origin, dir)
	if hit != Vector3.ZERO:
		cand.append_array(view.ids_near(hit, GROUND_SEARCH_M, Spatial.MASK_GROUND | Spatial.MASK_STRUCTURE))
	var best: int = 0
	var best_score: float = INF
	for id: int in cand:
		if not view.alive(id):
			continue
		var rel: Vector3 = view.pos(id) - origin
		var along: float = rel.dot(dir)
		if along <= 0.0:
			continue
		var miss: float = (rel - dir * along).length()
		var reach: float = maxf(view.radius(id), MIN_PICK_M) * PICK_SLACK
		if miss <= reach and along < best_score:
			best = id
			best_score = along
	return best


## Nearest live entity of `def_id` owned by `slot` to `from`; 0 when there is none. A ship still DOCKED on its factory's launch
## pad is skipped: a ship possessed there never leaves it (LaunchBay forgets it, the thrust launch rule serves service pads only).
static func nearest_own(view: SimView, slot: int, def_id: int, from: Vector3) -> int:
	var best: int = 0
	var best_d: float = INF
	var kind: int = DefRanges.kind_of(def_id)
	var list: PackedInt32Array = view.ships() if kind == DefRanges.K_SHIP else view.ids_near(from, Sphere.PLANET_RADIUS * 4.0, Spatial.MASK_GROUND)
	for id: int in list:
		if view.alive(id) and view.owner(id) == slot and view.def_id(id) == def_id and (view.flags(id) & EntityStore.F_DOCKED) == 0:
			var d: float = view.pos(id).distance_squared_to(from)
			if d < best_d:
				best = id
				best_d = d
	return best


## First live finished structure of `def_id` owned by `slot`; 0 when none.
static func own_structure(view: SimView, slot: int, def_id: int) -> int:
	for id: int in view.structures():
		if view.alive(id) and view.owner(id) == slot and view.def_id(id) == def_id and (view.flags(id) & EntityStore.F_BUILDING) == 0:
			return id
	return 0


static func _planet_hit(origin: Vector3, dir: Vector3) -> Vector3:
	var b: float = origin.dot(dir)
	var disc: float = b * b - (origin.length_squared() - Sphere.PLANET_RADIUS * Sphere.PLANET_RADIUS)
	if disc < 0.0:
		return Vector3.ZERO
	var t: float = -b - sqrt(disc)
	return origin + dir * t if t > 0.0 else Vector3.ZERO
