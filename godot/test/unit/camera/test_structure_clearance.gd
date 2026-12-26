extends GdUnitTestSuite
## K24 (UX-59 structure part): the chase camera stays outside the drawn meshes (PlaceholderMeshes scaled by the sim
## radius like EntityViewPool). On a pad structure only the tower block counts: a placed ship is framed as in open
## space and the block never hides a docked or hovering ship. Other structures: the camera goes over the roof (ground
## unit beside a bay, tower), without jumps, and nothing changes far from structures.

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


## A nose-up Dart standing `h` m over the base.
func _hover(c: ChaseController, h: float) -> void:
	c.follow(_base + _up * h, _up, _side, Vector3.ZERO)
	c.update(DT)


## The obstacle the driver passes for pad structure `id` at heading `fwd`: its tower block only.
func _block(id: StringName, fwd: Vector3) -> Array:
	var r: float = maxf(_defs.radius_of(int(_content.entity_index[id])), 1.0)
	var at: Vector3 = _base - fwd * (PlaceholderMeshes.PAD_BLOCK_Z * r)
	return [at, Vector2(PlaceholderMeshes.PAD_BLOCK_HALF.length(),
			PlaceholderMeshes.PAD_DECK_TOP + PlaceholderMeshes.PAD_BLOCK_HEIGHT) * r]


## A nose-up ship at `h` m over the pad with body up `body_up` for `frames`; the controller with the block and one without.
func _on_pad(id: StringName, body_up: Vector3, h: float, frames: int = 60) -> Array[ChaseController]:
	var block: Array = _block(id, _side)
	var c: ChaseController = _controller(Vector2.ZERO)
	var at: Vector3 = block[0]
	var size: Vector2 = block[1]
	c.set_structures(PackedVector3Array([at]), PackedVector2Array([size]))
	var free: ChaseController = _controller(Vector2.ZERO)
	for i: int in frames:
		for k: ChaseController in [c, free]:
			k.follow(_base + _up * h, _up, body_up, Vector3.ZERO)
			k.update(DT)
	return [c, free]


## True when the straight line from `from` to `to` passes through the block.
func _blocked(id: StringName, from: Vector3, to: Vector3) -> bool:
	var block: Array = _block(id, _side)
	var at: Vector3 = block[0]
	var size: Vector2 = block[1]
	for i: int in 200:
		var rel: Vector3 = from.lerp(to, float(i) / 200.0) - at
		var h: float = rel.dot(at.normalized())
		if h < size.y and (rel - at.normalized() * h).length() < size.x * 0.7:
			return true
	return false


## A placed ship (mission start, production) has its body up along the structure's nose: the view is the open one.
func test_a_placed_docked_dart_is_framed_exactly_as_in_open_space() -> void:
	for id: StringName in PAD_IDS:
		var pair: Array[ChaseController] = _on_pad(id, _side, DART_RADIUS)
		assert_bool(pair[0].xform.is_equal_approx(pair[1].xform)).override_failure_message(String(id)).is_true()
		assert_bool(_blocked(id, _base + _up * DART_RADIUS, pair[0].xform.origin)).is_false()


## Landing by hand leaves any heading; at every one the camera is outside the block and sees the ship past it.
func test_the_tower_block_never_stands_between_camera_and_ship() -> void:
	for id: StringName in PAD_IDS:
		var size: Vector2 = _block(id, _side)[1]
		for yaw: int in 16:
			for h: float in [DART_RADIUS, 15.0, 30.0]:
				var body_up: Vector3 = _side.rotated(_up, TAU * float(yaw) / 16.0)
				var c: ChaseController = _on_pad(id, body_up, h)[0]
				var what: String = "%s yaw %d h %.0f" % [id, yaw, h]
				var at: Vector3 = _block(id, _side)[0]
				var rel: Vector3 = c.xform.origin - at
				var up_b: float = rel.dot(at.normalized())
				assert_bool(up_b > size.y or (rel - at.normalized() * up_b).length() > size.x).override_failure_message(
						what + " inside").is_true()
				assert_bool(_blocked(id, _base + _up * h, c.xform.origin)).override_failure_message(what + " hidden").is_false()
				assert_float(c.xform.origin.dot(_up) - Sphere.PLANET_RADIUS).is_greater(size.y * 0.05)


func test_flying_across_a_roof_is_continuous_and_ends_as_without_it() -> void:
	for id: StringName in BAY_IDS:
		var size: Vector2 = _size(id)
		var c: ChaseController = _controller(size)
		var free: ChaseController = _controller(Vector2.ZERO)
		var speed: float = 90.0
		var prev: Vector3 = Vector3.ZERO
		var prev_fwd: Vector3 = Vector3.ZERO
		for i: int in 400:
			var x: float = speed * DT * float(i - 200)
			var p: Vector3 = (_base + _up * 40.0 + _side * x).normalized() * (Sphere.PLANET_RADIUS + 40.0)
			for k: ChaseController in [c, free]:
				k.follow(p, _side, _up, _side * speed)
				k.update(DT)
			_assert_outside(c.xform.origin, size, "%s frame %d" % [id, i])
			if i > 0:
				assert_float(c.xform.origin.distance_to(prev)).override_failure_message(
						"%s frame %d jumps" % [id, i]).is_less(speed * DT * 3.0)
				assert_float(rad_to_deg((-c.xform.basis.z).angle_to(prev_fwd))).override_failure_message(
						"%s frame %d turns" % [id, i]).is_less(6.0)
			prev = c.xform.origin
			prev_fwd = -c.xform.basis.z
		assert_bool(c.xform.is_equal_approx(free.xform)).override_failure_message(String(id)).is_true()


## Take-off: the ship accelerates straight up and the view swings from the hover view to the climb; it stays in frame.
func test_a_vertical_take_off_keeps_the_ship_in_frame() -> void:
	var c: ChaseController = _controller(Vector2.ZERO)
	var h: float = DART_RADIUS
	var limit: float = CameraTuning.load_file().num("chase", "frame_max_deg", 0.0)
	for i: int in 150:
		var vs: float = minf(20.0 * DT * float(i), 80.0)
		h += vs * DT
		var p: Vector3 = _base + _up * h
		c.follow(p, _up, _side, _up * vs)
		c.update(DT)
		var off: float = rad_to_deg((-c.xform.basis.z).angle_to(p - c.xform.origin))
		assert_float(off).override_failure_message("frame %d" % i).is_less(limit + 0.5)


## Lifted, the camera turns by the same angle as the direction to the unit: the unit keeps its place on screen.
func test_a_lifted_camera_keeps_the_unit_where_it_was_on_screen() -> void:
	var size: Vector2 = _size(&"shipyard")
	var c: ChaseController = _controller(size)
	var free: ChaseController = _controller(Vector2.ZERO)
	var p: Vector3 = _base + _up * 20.0
	for k: ChaseController in [c, free]:
		k.follow(p, _side, _up, _side * 30.0)
		k.update(DT)
	assert_float(c.xform.origin.distance_to(free.xform.origin)).is_greater(20.0)
	var lifted: Vector3 = c.xform.basis.inverse() * (p - c.xform.origin).normalized()
	var open: Vector3 = free.xform.basis.inverse() * (p - free.xform.origin).normalized()
	assert_float(rad_to_deg(lifted.angle_to(open))).is_less(3.0)


## Ordinary flight past (and through) a building: the shift is rate limited, the view turns no harder than a swing of
## that size, and outside the wall nothing moves at all.
func test_passing_a_shipyard_at_120_shifts_the_camera_only_as_needed_and_gently() -> void:
	var size: Vector2 = _size(&"shipyard")
	var tuning: CameraTuning = CameraTuning.load_file()
	var limit: float = tuning.num("chase/structure", "flight_shift_mps", 0.0)
	var wall: float = size.x + tuning.num("chase/structure", "clearance_m", 0.0)
	var speed: float = 120.0
	var across: Vector3 = _up.cross(_side)
	var worst: float = 0.0
	for off: float in [wall + 23.0, wall + 1.0, wall - 3.0, wall * 0.5, 0.0]:
		var c: ChaseController = _controller(size)
		var free: ChaseController = _controller(Vector2.ZERO)
		var prev: Vector3 = Vector3.ZERO
		for i: int in 360:
			var p: Vector3 = (_base + across * off + _side * (speed * DT * float(i - 180)) + _up * 30.0).normalized() \
					* (Sphere.PLANET_RADIUS + 30.0)
			for k: ChaseController in [c, free]:
				k.follow(p, _side, p.normalized(), _side * speed)
				k.update(DT)
			var shift: Vector3 = c.xform.origin - free.xform.origin
			var what: String = "off %.0f frame %d" % [off, i]
			if off > wall:
				assert_bool(c.xform == free.xform).override_failure_message(what + " moved").is_true()
			assert_float(shift.distance_to(prev)).override_failure_message(what + " fast").is_less(limit * DT * 1.05)
			assert_float(rad_to_deg((-c.xform.basis.z).angle_to(-free.xform.basis.z))).is_less(60.0)
			_assert_outside(c.xform.origin, size, what)
			worst = maxf(worst, shift.length())
			prev = shift
		assert_float(c.xform.origin.distance_to(free.xform.origin)).is_less(0.1)
		if off == wall - 3.0:
			assert_float(worst).override_failure_message("a graze moves the camera by the graze").is_less(5.0)
		worst = 0.0


func test_a_structure_that_appears_or_goes_moves_the_camera_over_a_short_time() -> void:
	var size: Vector2 = _size(&"shipyard")
	var c: ChaseController = _controller(Vector2.ZERO)
	var prev: Vector3 = Vector3.ZERO
	var moved: int = 0
	for i: int in 240:
		if i == 20:
			c.set_structures(PackedVector3Array([_base]), PackedVector2Array([size]))
		if i == 140:
			c.set_structures(PackedVector3Array(), PackedVector2Array())
		_hover(c, DART_RADIUS)
		if i > 0:
			var step: float = c.xform.origin.distance_to(prev)
			assert_float(step).override_failure_message("frame %d" % i).is_less(2.0)
			moved += 1 if step > 0.1 else 0
		prev = c.xform.origin
	assert_int(moved).override_failure_message("in and out again").is_greater(60)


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
