extends GdUnitTestSuite
## K24 (UX-59 structure part): the chase camera stays outside the drawn structure mesh (measured from
## PlaceholderMeshes, scaled by the sim radius like EntityViewPool) for a ship docked, taking off and landing on
## every structure with a pad, and for a ground unit parked beside a production bay; it never jumps on the way
## in or out, looks at the followed unit when lifted, and changes nothing far from structures.

const DT: float = 1.0 / 60.0
const DART_RADIUS: float = 6.0
const PAD_IDS: Array[StringName] = [&"core", &"outpost", &"pad", &"hangar", &"relay_station"]
const BAY_IDS: Array[StringName] = [&"shipyard", &"vehicle_bay"]

var _content: ContentSet
var _defs: WorldDefs
var _up: Vector3 = Vector3(0.6, 0.64, 0.48).normalized()
var _side: Vector3
var _base: Vector3


func before() -> void:
	_content = Ai16Kit.content()
	_defs = WorldDefs.new(_content)
	_side = _up.cross(Vector3.UP).normalized()
	_base = _up * Sphere.PLANET_RADIUS


## (circumradius m, roof height m) of the drawn mesh of structure `id`.
func _size(id: StringName) -> Vector2:
	var r: float = maxf(_defs.radius_of(int(_content.entity_index[id])), 1.0)
	var box: AABB = PlaceholderMeshes.mesh_for(DefRanges.K_STRUCTURE).get_aabb()
	return Vector2(maxf(absf(box.position.x), absf(box.end.x)), box.end.y) * r


func _controller(size: Vector2) -> ChaseController:
	var c: ChaseController = ChaseController.new(CameraTuning.load_file())
	c.ground_radius = func(_d: Vector3) -> float: return Sphere.PLANET_RADIUS
	var sd: ShipDef = _content.ships[int(_content.entity_index[&"dart"]) - DefRanges.SHIP_BASE]
	c.set_ship(sd.v_cruise, sd.v_dive_max, sd.presentation.raw)
	if size != Vector2.ZERO:
		c.set_structures(PackedVector3Array([_base]), PackedVector2Array([size]))
	return c


## Camera (height, horizontal distance) in the structure's frame.
func _local(cam: Vector3) -> Vector2:
	var d: Vector3 = cam - _base
	var h: float = d.dot(_up)
	return Vector2((d - _up * h).length(), h)


func _assert_outside(cam: Vector3, size: Vector2, what: String) -> void:
	var l: Vector2 = _local(cam)
	assert_bool(l.x > size.x or l.y > size.y).override_failure_message(
			"%s: camera inside the mesh (rho %.1f / %.1f, h %.1f / %.1f)" % [what, l.x, size.x, l.y, size.y]).is_true()


func _aim_error_deg(c: ChaseController, p: Vector3) -> float:
	return rad_to_deg((-c.xform.basis.z).angle_to(p - c.xform.origin))


## Nose-up Dart standing at `h` m over the pad, climbing at `vs`.
func _hover(c: ChaseController, h: float, vs: float) -> Vector3:
	var p: Vector3 = _base + _up * h
	c.follow(p, _up, _side, _up * vs)
	c.update(DT)
	return p


func test_docked_dart_is_seen_from_outside_every_pad_structure() -> void:
	for id: StringName in PAD_IDS:
		var size: Vector2 = _size(id)
		var c: ChaseController = _controller(size)
		var p: Vector3 = Vector3.ZERO
		for i: int in 60:
			p = _hover(c, DART_RADIUS, 0.0)
		_assert_outside(c.xform.origin, size, String(id))
		assert_float(_aim_error_deg(c, p)).override_failure_message(String(id)).is_less(1.0)
		assert_float(c.xform.basis.determinant()).is_equal_approx(1.0, 0.001)


func test_take_off_and_landing_by_hand_stay_outside_and_never_jump() -> void:
	for id: StringName in PAD_IDS:
		var size: Vector2 = _size(id)
		var c: ChaseController = _controller(size)
		var prev: Vector3 = Vector3.ZERO
		var speed: float = 40.0
		var frames: int = ceili(200.0 / (speed * DT))
		for i: int in frames * 2:
			var up_leg: bool = i < frames
			var h: float = DART_RADIUS + speed * DT * float(i if up_leg else frames * 2 - i)
			var _p: Vector3 = _hover(c, h, speed if up_leg else -speed)
			_assert_outside(c.xform.origin, size, "%s frame %d" % [id, i])
			if i > 0:
				assert_float(c.xform.origin.distance_to(prev)).override_failure_message(
						"%s frame %d jumps" % [id, i]).is_less(speed * DT * 2.0)
			prev = c.xform.origin


func test_flying_out_of_the_structure_is_continuous_and_ends_as_without_it() -> void:
	for id: StringName in PAD_IDS:
		var size: Vector2 = _size(id)
		var c: ChaseController = _controller(size)
		var free: ChaseController = _controller(Vector2.ZERO)
		var speed: float = 90.0
		var prev: Vector3 = Vector3.ZERO
		var prev_fwd: Vector3 = Vector3.ZERO
		for i: int in 400:
			var x: float = maxf(0.0, speed * DT * float(i - 60))
			var p: Vector3 = (_base + _up * 20.0 + _side * x).normalized() * (Sphere.PLANET_RADIUS + 20.0)
			for k: ChaseController in [c, free]:
				k.follow(p, _side, _up, _side * (speed if x > 0.0 else 0.0))
				k.update(DT)
			if i > 0:
				assert_float(c.xform.origin.distance_to(prev)).override_failure_message(
						"%s frame %d jumps" % [id, i]).is_less(speed * DT * 3.0)
				assert_float(rad_to_deg((-c.xform.basis.z).angle_to(prev_fwd))).override_failure_message(
						"%s frame %d turns" % [id, i]).is_less(6.0)
			prev = c.xform.origin
			prev_fwd = -c.xform.basis.z
		assert_bool(c.xform.is_equal_approx(free.xform)).override_failure_message(String(id)).is_true()


func test_a_crawler_parked_beside_a_bay_keeps_its_camera_outside() -> void:
	var di: int = int(_content.entity_index[&"siege_crawler"])
	var gd: GroundUnitDef = _content.ground_units[di - DefRanges.GROUND_BASE]
	for id: StringName in BAY_IDS:
		var size: Vector2 = _size(id)
		for yaw: int in 8:
			var c: ChaseController = _controller(size)
			c.set_mode(ChaseController.Mode.GROUND)
			c.set_ship(INF, INF, {"camera": {"chase_distance_m": 41.0}})
			var p: Vector3 = (_base + _side * (size.x + gd.bounding_radius)).normalized() \
					* (Sphere.PLANET_RADIUS + gd.bounding_radius * 0.5)
			var fwd: Vector3 = CamMath.perp(_side.rotated(_up, TAU * float(yaw) / 8.0), p.normalized()).normalized()
			c.follow(p, fwd, p.normalized(), Vector3.ZERO)
			c.update(DT)
			_assert_outside(c.xform.origin, size, "%s yaw %d" % [id, yaw])


func test_nothing_changes_far_from_structures() -> void:
	var size: Vector2 = _size(&"core")
	var c: ChaseController = _controller(size)
	var free: ChaseController = _controller(Vector2.ZERO)
	var far: Vector3 = (_base + _side * 600.0).normalized() * (Sphere.PLANET_RADIUS + 10.0)
	for k: ChaseController in [c, free]:
		k.follow(far, _side, far.normalized(), _side * 30.0)
		k.update(DT)
	assert_bool(c.xform == free.xform).is_true()


func test_a_possessed_tower_looks_along_its_aim_from_above_its_own_roof() -> void:
	var size: Vector2 = _size(&"autocannon_turret")
	var c: ChaseController = _controller(size)
	var free: ChaseController = _controller(Vector2.ZERO)
	for k: ChaseController in [c, free]:
		k.set_mode(ChaseController.Mode.TURRET)
		k.follow(_base + _up * 2.0, _side, _up, Vector3.ZERO)
		k.update(DT)
	_assert_outside(c.xform.origin, size, "turret")
	assert_bool(c.xform.basis.is_equal_approx(free.xform.basis)).is_true()


func test_lift_is_zero_beyond_reach_and_continuous_toward_the_axis() -> void:
	var size: Vector2 = _size(&"core")
	var s: StructureClearance = StructureClearance.new()
	s.configure(CameraTuning.load_file())
	s.set_structures(PackedVector3Array([_base]), PackedVector2Array([size]))
	var prev: float = 0.0
	for i: int in range(3000, -1, -1):
		var cam: Vector3 = (_base + _side * (float(i) * 0.1)).normalized() * (Sphere.PLANET_RADIUS + 10.0)
		var lift: float = s.lift(cam)
		assert_float(absf(lift - prev)).is_less(0.5)
		prev = lift
	assert_float(prev).is_greater(size.y - 10.0)
	assert_float(s.lift((_base + _side * 300.0).normalized() * (Sphere.PLANET_RADIUS + 1.0))).is_equal(0.0)
	assert_float(s.lift(-_base)).override_failure_message("the far side of the moon").is_equal(0.0)
