class_name ScriptRoute extends RefCounted
## Route legs of a script wave (05 s7.10, s3.2): nothing in the sim completes a unit's MOVE, so the director sends one leg
## at a time and takes the next when a member is within the arrival radius of `order_rules.json` (ground distance), or when
## the leg's flight limit runs out (its length at the slowest member's cruise speed).

var ship_m: float = 0.0
var ground_m: float = 0.0
var _speeds: Dictionary = {}   ## def_id -> cruise speed (m/s), loaded where the class has one


func _init(ship_radius_m: float, ground_radius_m: float) -> void:
	ship_m = ship_radius_m
	ground_m = ground_radius_m


## From the content set; null without both arrival radii.
static func from_content(c: ContentSet) -> ScriptRoute:
	var raw: Dictionary = c.order_rules.raw if c.order_rules != null else {}
	var ship: float = Def.num(raw.get("arrival_radius_ship_m", 0.0))
	var ground: float = Def.num(raw.get("arrival_radius_ground_m", 0.0))
	if ship <= 0.0 or ground <= 0.0:
		return null
	var out: ScriptRoute = ScriptRoute.new(ship, ground)
	for sd: ShipDef in c.ships:
		out._speeds[c.entity_index.get(sd.id, -1)] = sd.v_cruise_loaded if sd.v_cruise_loaded > 0.0 else sd.v_cruise
	for g: GroundUnitDef in c.ground_units:
		out._speeds[c.entity_index.get(g.id, -1)] = g.ground_speed_loaded if g.ground_speed_loaded > 0.0 else g.ground_speed
	return out


## Metres over the reference sphere between two places (positions or directions).
static func arc_m(from: Vector3, to: Vector3) -> float:
	return from.angle_to(to) * Sphere.PLANET_RADIUS


## The first leg's length: from the member farthest from `to`.
func farthest_m(v: SimView, ids: PackedInt32Array, to: Vector3) -> float:
	var out: float = 0.0
	for id: int in ids:
		if v.alive(id):
			out = maxf(out, arc_m(v.pos(id), to))
	return out


## Game time a leg of `length_m` may take: `leg_slack_s` plus `leg_factor` times the flight at the slowest live member's
## cruise speed, never above `leg_timeout_s` (which alone applies when no member has a speed).
func limit_s(v: SimView, ids: PackedInt32Array, length_m: float, p: BookParams) -> float:
	var slowest: float = INF
	for id: int in ids:
		var u: float = _speeds.get(v.def_id(id), 0.0) if v.alive(id) else 0.0
		if u > 0.0:
			slowest = minf(slowest, u)
	return p.leg_timeout_s if slowest == INF else minf(p.leg_timeout_s, p.leg_slack_s + p.leg_factor * length_m / slowest)


## True once any member of `ids` is within its arrival radius of `point`.
func arrived(v: SimView, ids: PackedInt32Array, point: Vector3) -> bool:
	for id: int in ids:
		var r: float = ship_m if v.def_kind(id) == EntityStore.K_SHIP else ground_m
		if v.alive(id) and Guidance.ground_dist(v.pos(id), point) <= r:
			return true
	return false
