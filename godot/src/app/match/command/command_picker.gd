class_name CommandPicker extends RefCounted
## APP-05: screen <-> world for the match's selection, orders and placement. Reads the SimView and the match camera only.
## Positions are viewport du (the intents' `pos`). Allocates on a click, never per frame for nothing selected.

const GROUND_STEPS: int = 4          ## terrain fixed-point iterations of the cursor ray
const FAR_M: float = 1000000.0
const BACK_DOT: float = -0.05        ## an entity is hidden when its up vector points this far away from the camera
const RANGE_FACTOR: float = 4.0      ## ground units are searched within this many planet radii (all of them)

var controller: MatchController = null
var camera: Camera3D = null


func bind(p_controller: MatchController, p_camera: Camera3D) -> void:
	controller = p_controller
	camera = p_camera


func team() -> int:
	return controller.setup.slot_of(controller.local_slot()).team


## Alive ships, ground units, structures and wrecks the local team may see.
func candidates() -> PackedInt32Array:
	var v: SimView = controller.view()
	var out: PackedInt32Array = PackedInt32Array()
	var mine: int = team()
	var all: PackedInt32Array = v.ships().duplicate()
	all.append_array(v.ids_near(camera.global_position, Sphere.PLANET_RADIUS * RANGE_FACTOR, Spatial.MASK_GROUND))
	all.append_array(v.structures())
	all.append_array(v.wrecks())
	for id: int in all:
		if v.alive(id) and (v.team(id) == mine or v.visible_to(mine, id)):
			var _a: bool = out.append(id)
	return out


## The point an entity is picked and marked at: its position, a structure raised by half its radius.
func anchor(id: int) -> Vector3:
	var v: SimView = controller.view()
	var p: Vector3 = v.pos(id)
	if DefRanges.kind_of(v.def_id(id)) == DefRanges.K_STRUCTURE:
		p += p.normalized() * (v.radius(id) * 0.5)
	return p


## True when a world point is in front of the camera and not behind the moon.
func on_screen(p: Vector3) -> bool:
	if camera.is_position_behind(p):
		return false
	return p.normalized().dot((camera.global_position - p).normalized()) > BACK_DOT


func screen_of(p: Vector3) -> Vector2:
	return camera.unproject_position(p)


## Screen radius of a world sphere of `radius_m` at `p`.
func screen_radius(p: Vector3, radius_m: float) -> float:
	var d: float = maxf(camera.global_position.distance_to(p), 1.0)
	var half_h: float = camera.get_viewport().get_visible_rect().size.y * 0.5
	return radius_m / d * half_h / tan(deg_to_rad(camera.fov) * 0.5)


## The pick radius class of the router's active input class.
func device() -> PickMath.PickDevice:
	match controller.router.input_class():
		InputClass.Kind.GAMEPAD:
			return PickMath.PickDevice.GAMEPAD
		InputClass.Kind.TOUCH:
			return PickMath.PickDevice.TOUCH
	return PickMath.PickDevice.POINTER


## Entity under `pos` (06 s7.2), 0 for none. The footprint of a big thing counts, not only its centre.
func pick(pos: Vector2) -> int:
	var v: SimView = controller.view()
	var mine: int = team()
	var ids: PackedInt32Array = PackedInt32Array()
	var screen: PackedVector2Array = PackedVector2Array()
	var cats: PackedInt32Array = PackedInt32Array()
	var depth: PackedFloat32Array = PackedFloat32Array()
	for id: int in candidates():
		var p: Vector3 = anchor(id)
		if not on_screen(p):
			continue
		var at: Vector2 = screen_of(p)
		var gap: float = maxf(0.0, pos.distance_to(at) - screen_radius(p, v.radius(id)))
		var cat: PickMath.Category = PickMath.Category.OTHER
		if v.team(id) == mine:
			cat = PickMath.Category.OWN_STRUCTURE if is_structure(id) else PickMath.Category.OWN_UNIT
		var _a: bool = ids.append(id)
		var _b: bool = screen.append(pos + Vector2(gap, 0.0))
		var _c: bool = cats.append(cat)
		var _d: bool = depth.append(camera.global_position.distance_to(p))
	var i: int = PickMath.pick(pos, screen, cats, depth, device())
	return ids[i] if i >= 0 else 0


func is_structure(id: int) -> bool:
	return DefRanges.kind_of(controller.view().def_id(id)) == DefRanges.K_STRUCTURE


## Own-team entities whose anchor is inside `inside` (Callable(Vector2) -> bool); units first, structures only when there
## are no units (06 s7.2).
func own_inside(inside: Callable) -> PackedInt32Array:
	var v: SimView = controller.view()
	var mine: int = team()
	var ids: PackedInt32Array = PackedInt32Array()
	var units: PackedByteArray = PackedByteArray()
	for id: int in candidates():
		if v.team(id) != mine or DefRanges.kind_of(v.def_id(id)) == DefRanges.K_NONE:
			continue
		var p: Vector3 = anchor(id)
		if on_screen(p) and inside.call(screen_of(p)):
			var _a: bool = ids.append(id)
			var _b: bool = units.append(0 if is_structure(id) else 1)
	return PickMath.box_filter(ids, units)


## The terrain point under `pos`; Vector3.ZERO when the ray misses the moon.
func ground_at(pos: Vector2) -> Vector3:
	var o: Vector3 = camera.project_ray_origin(pos)
	var d: Vector3 = camera.project_ray_normal(pos)
	var h: float = 0.0
	var hit: Vector3 = Vector3.ZERO
	for _i: int in GROUND_STEPS:
		var r: float = Sphere.PLANET_RADIUS + h
		var b: float = o.dot(d)
		var disc: float = b * b - (o.length_squared() - r * r)
		if disc < 0.0:
			return Vector3.ZERO
		var t: float = -b - sqrt(disc)
		if t <= 0.0 or t > FAR_M:
			return Vector3.ZERO
		hit = o + d * t
		h = controller.terrain().height_at(hit.normalized())
	return hit


## A world point on the terrain (plus `lift` m) in the direction of `p`.
func on_terrain(p: Vector3, lift: float) -> Vector3:
	var n: Vector3 = p.normalized()
	return n * (Sphere.PLANET_RADIUS + controller.terrain().height_at(n) + lift)
