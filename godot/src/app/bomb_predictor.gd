class_name BombPredictor extends RefCounted
## The 06 s6.3 bomb predictor `app` runs for the possessed ship (UX-39): 15 Hz, dt 1/15 s, horizon 8 s (120 steps), the
## sim's own `Kinematics.step_projectile` through `Ballistics.predict_impact` (CF transport, gravity, the terrain on the way).
## `hit_predicted` is the s3.6 / s6.3 predicate that feeds `AssistContext.bomb_hit_predicted`: the impact point is within
## `HIT_RADIUS_M` of an enemy structure footprint or an enemy ground unit. A structure's footprint is its centre disc of
## `max(w, h) / 2` build cells (the rotation is not in SimView, so the larger half-extent bounds it); a ground unit counts
## from its centre. Nothing here keeps state but the caller-owned scratch.

const HZ: int = 15                  ## 06 s6.3: the predictor runs at 15 Hz
const HORIZON_S: float = 8.0        ## 06 s6.3: 120 steps of 1/15 s
const HIT_RADIUS_M: float = 15.0    ## 06 s3.6 bomb release / s6.3 sight ring: within 15 m of an enemy footprint or ground unit

var _scratch: ProjectileState = ProjectileState.new()
var _content: ContentSet
var _bomb: ProjectileDef = null
var _reach_m: float = 0.0           ## largest footprint half-extent: the ids_near radius is HIT_RADIUS_M + this


func _init(content: ContentSet) -> void:
	_content = content
	var i: int = content.projectile_index.get(&"bomb", -1)
	if i >= 0:
		_bomb = content.projectiles[i - DefRanges.PROJECTILE_BASE]
	for sd: StructureDef in content.structures:
		_reach_m = maxf(_reach_m, _half_extent_m(sd))


## Cell edge in metres of the build grid at the surface (one cube face spans a quarter turn).
static func cell_m() -> float:
	return Sphere.PLANET_RADIUS * PI * 0.5 / float(Sphere.GRID_BUILD)


static func _half_extent_m(sd: StructureDef) -> float:
	if sd.footprint.size() < 2:
		return 0.0
	return float(maxi(sd.footprint[0], sd.footprint[1])) * 0.5 * cell_m()


## Release point `p` of a carrier moving at `v`: Vector4 xyz impact, w time of flight; `Ballistics.NO_IMPACT` past the
## horizon or without a bomb def.
func impact(p: Vector3, v: Vector3, terrain: Terrain) -> Vector4:
	if _bomb == null:
		return Ballistics.NO_IMPACT
	var dt: float = 1.0 / float(HZ)
	return Ballistics.predict_impact(p, v, _bomb, _content.rules, terrain, dt, dt, 0.0, int(HORIZON_S * float(HZ)), _scratch)


## The predicate on a point: an enemy (of `team`) structure footprint or ground unit within HIT_RADIUS_M of `point`.
func hit_at(point: Vector3, team: int, view: SimView) -> bool:
	var near: PackedInt32Array = view.ids_near(point, HIT_RADIUS_M + _reach_m, Spatial.MASK_STRUCTURE | Spatial.MASK_GROUND)
	for id: int in near:
		if view.team(id) == team or view.team(id) < 0:
			continue
		var gap: float = point.distance_to(view.pos(id))
		var kind: int = DefRanges.kind_of(view.def_id(id))
		if kind == DefRanges.K_STRUCTURE:
			gap -= _half_extent_m(_content.structures[view.def_id(id) - DefRanges.STRUCTURE_BASE])
		if gap <= HIT_RADIUS_M:
			return true
	return false


## Full predictor: release of the possessed ship `id` now, impact then the predicate.
func hit_predicted(id: int, view: SimView, terrain: Terrain) -> bool:
	var r: Vector4 = impact(view.pos(id), view.vel(id), terrain)
	return Ballistics.has_impact(r) and hit_at(Vector3(r.x, r.y, r.z), view.team(id), view)
