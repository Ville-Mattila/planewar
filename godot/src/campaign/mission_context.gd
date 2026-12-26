class_name MissionContext extends RefCounted
## One tick's inputs and shared lookups for the objective and fail evaluators (GD-29). Built once by `MissionRuntime`; the
## evaluators only read it. Names in params ("outpost", "mid_trap_2") resolve through `def_resolver` and `features`.

var view: SimView = null
var events: Array[SimEvent] = []
var t_s: float = 0.0
var dt_s: float = 0.0
var tick_hz: int = 1
var slot: int = -1
var team: int = -1
var teams: PackedInt32Array = PackedInt32Array()
var features: Dictionary = {}              ## StringName -> Vector3 world position of a map feature
var def_resolver: Callable = Callable()    ## StringName -> int (ContentDB.def_index by default)
var camera_tier: StringName = &""          ## latest tier reported by ui
var tiers_seen: Dictionary = {}            ## StringName -> true, every tier ever reported
var pilot_assist: bool = false
var window_ticks: int = 0                 ## `scoring.json` `assist.window_s` in ticks (A-221)
var marks: Dictionary = {}                ## victim id -> tick of the player's last hit on it (saved)
var snap: MissionSnapshot = MissionSnapshot.new()
var stock: Vector3 = Vector3.ZERO          ## the player's team: ore, ice, power ratio
var prev_stock: Vector3 = Vector3.ZERO
var has_prev: bool = false
var _defs: Dictionary = {}


func def_id_of(name: Variant) -> int:
	var key: StringName = StringName(str(name))
	if key == &"":
		return -1
	if not _defs.has(key):
		var resolved: int = -1
		if def_resolver.is_valid():
			resolved = def_resolver.call(key)
		_defs[key] = resolved
	var cached: int = _defs[key]
	return cached


## Def id named by `params[key]`, -1 when the key is absent (= any) and -2 when it names nothing known.
func def_param(p: Dictionary, key: String) -> int:
	if not p.has(key):
		return -1
	var d: int = def_id_of(p[key])
	return d if d >= 0 else -2


func feature(name: Variant) -> Vector3:
	return features.get(StringName(str(name)), Vector3.ZERO)


## `near_feature` + `radius_m` filter (true when the params carry none).
func near(p: Dictionary, at: Vector3) -> bool:
	if not p.has("near_feature"):
		return true
	var r: float = Def.num(p.get("radius_m", 0.0))
	return features.has(StringName(str(p["near_feature"]))) and at.distance_to(feature(p["near_feature"])) <= r


func num(p: Dictionary, key: String, fallback: float) -> float:
	return Def.num(p[key]) if p.has(key) else fallback


func count_param(p: Dictionary) -> int:
	return maxi(1, roundi(num(p, "count", 1.0)))


func altitude(at: Vector3) -> float:
	return at.length() - Sphere.PLANET_RADIUS


func owner_of(id: int) -> int:
	return view.owner(id) if view.alive(id) else snap.owner_of(id)


func def_of_id(id: int) -> int:
	return view.def_id(id) if view.alive(id) else snap.def_of(id)


## Ships the player is flying right now.
func possessed_ships() -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for id: int in view.ships():
		if view.possessor(id) == slot:
			var _a: bool = out.append(id)
	return out
