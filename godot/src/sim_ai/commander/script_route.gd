class_name ScriptRoute extends RefCounted
## Route legs of a script wave (05 s7.10, s3.2): nothing in the sim completes a unit's MOVE, so the director sends one leg
## at a time and takes the next when a member is within the arrival radius of `order_rules.json` (ground distance).

var ship_m: float = 0.0
var ground_m: float = 0.0


func _init(ship_radius_m: float, ground_radius_m: float) -> void:
	ship_m = ship_radius_m
	ground_m = ground_radius_m


## From the raw `order_rules.json`; null without both arrival radii.
static func from_rules(raw: Dictionary) -> ScriptRoute:
	var ship: float = Def.num(raw.get("arrival_radius_ship_m", 0.0))
	var ground: float = Def.num(raw.get("arrival_radius_ground_m", 0.0))
	return ScriptRoute.new(ship, ground) if ship > 0.0 and ground > 0.0 else null


## True once any member of `ids` is within its arrival radius of `point`.
func arrived(v: SimView, ids: PackedInt32Array, point: Vector3) -> bool:
	for id: int in ids:
		var r: float = ship_m if v.def_kind(id) == EntityStore.K_SHIP else ground_m
		if v.alive(id) and Guidance.ground_dist(v.pos(id), point) <= r:
			return true
	return false
