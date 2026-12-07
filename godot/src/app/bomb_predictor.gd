class_name BombPredictor extends RefCounted
## The 06 s6.3 bomb predictor `app` runs for the possessed ship (UX-39): 15 Hz, dt 1/15 s, horizon 8 s (120 steps), the
## sim's own `Kinematics.step_projectile` through `Ballistics.predict_impact` (CF transport, gravity, the terrain on the way).
## `hit_predicted` is the s3.6 / s6.3 predicate that feeds `AssistContext.bomb_hit_predicted`: the impact point is within
## `HIT_RADIUS_M` of an enemy structure footprint or an enemy ground unit. A structure is measured as the bomb measures it
## (sim/combat CB4): `Blast.rect_distance` to its footprint rectangle, `footprint[0]` cells along fwd x up and `footprint[1]`
## along fwd, on the basis `SimView.basis(id)` returns (columns fwd x up, up, -fwd); a ground unit counts from its centre.
## Nothing here keeps state but the caller-owned scratch.

const HZ: int = 15                  ## 06 s6.3: the predictor runs at 15 Hz
const HORIZON_S: float = 8.0        ## 06 s6.3: 120 steps of 1/15 s
const HIT_RADIUS_M: float = 15.0    ## 06 s3.6 bomb release / s6.3 sight ring: within 15 m of an enemy footprint or ground unit

var _scratch: ProjectileState = ProjectileState.new()
var _content: ContentSet
var _bomb: ProjectileDef = null
var _reach_m: float = 0.0           ## largest footprint half-diagonal: the ids_near radius is HIT_RADIUS_M + this


func _init(content: ContentSet) -> void:
	_content = content
	var i: int = content.projectile_index.get(&"bomb", -1)
	if i >= 0:
		_bomb = content.projectiles[i - DefRanges.PROJECTILE_BASE]
	for sd: StructureDef in content.structures:
		_reach_m = maxf(_reach_m, _half_diagonal_m(sd))


static func _half_diagonal_m(sd: StructureDef) -> float:
	var w: int = sd.footprint[0] if sd.footprint.size() > 0 else 1
	var h: int = sd.footprint[1] if sd.footprint.size() > 1 else w
	return Vector2(float(w), float(h)).length() * 0.5 * WorldDefs.build_cell_m()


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
		if DefRanges.kind_of(view.def_id(id)) == DefRanges.K_STRUCTURE:
			gap = _structure_gap(point, id, view)
		if gap <= HIT_RADIUS_M:
			return true
	return false


## `Blast.edge_distance`'s geometry on the view: footprint[0] cells along fwd x up, footprint[1] along fwd (h = w when absent).
func _structure_gap(point: Vector3, id: int, view: SimView) -> float:
	var sd: StructureDef = _content.structures[view.def_id(id) - DefRanges.STRUCTURE_BASE]
	var w: int = sd.footprint[0] if sd.footprint.size() > 0 else 1
	var h: int = sd.footprint[1] if sd.footprint.size() > 1 else w
	var cell: float = WorldDefs.build_cell_m()
	var b: Basis = view.basis(id)
	return Blast.rect_distance(point - view.pos(id), -b.z, b.y, float(w) * cell * 0.5, float(h) * cell * 0.5)


## Full predictor: release of the possessed ship `id` now, impact then the predicate.
func hit_predicted(id: int, view: SimView, terrain: Terrain) -> bool:
	var r: Vector4 = impact(view.pos(id), view.vel(id), terrain)
	return Ballistics.has_impact(r) and hit_at(Vector3(r.x, r.y, r.z), view.team(id), view)
