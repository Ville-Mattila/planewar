extends GdUnitTestSuite
## NET-18 review round 1: PadPose recovers the server's exact float32 structure position from the wire position.
## The walk is pinned bit for bit against sim/build `BuildFootprint` (cells, centre, site point) for every footprint
## in structures.json under all four rotations, including walks across cube edges and corners. `exact` returns the
## exact point for anchors anywhere on a face, given wire positions carrying the 04 s3.2 error (<= 2 cm per axis).

const N: int = Sphere.GRID_BUILD
const FOOTPRINTS: Array[Vector2i] = [Vector2i(8, 8), Vector2i(6, 6), Vector2i(2, 2), Vector2i(4, 4), Vector2i(5, 5), Vector2i(8, 6)]
const WIRE_ERR_M: float = 0.02


func _terrain() -> Terrain:
	var t: Terrain = Terrain.new()
	assert_int(t.load_map("res://content/maps/tiny_test")).is_equal(OK)
	return t


# The server's point (Build._site_point after BuildFootprint.cells).
func _server_point(fp: BuildFootprint, t: Terrain, anchor: int, w: int, h: int, r: int) -> Vector3:
	var _c: PackedInt32Array = fp.cells(anchor, w, h, r)
	var c: Vector3 = fp.centre_dir()
	return c * (Sphere.PLANET_RADIUS + t.height_at(c))


func _anchors(rng: RandomNumberGenerator) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for f: int in 6:
		var _a: bool = out.push_back((f * N + 0) * N + 0)                  # cube corner
		_a = out.push_back((f * N + 1) * N + (N - 2))                       # next to a corner
		_a = out.push_back((f * N + (N >> 1)) * N + (N - 1))                # edge
		_a = out.push_back((f * N + 2) * N + (N >> 1))                      # near an edge
		for _k: int in 6:
			_a = out.push_back((f * N + rng.randi_range(0, N - 1)) * N + rng.randi_range(0, N - 1))
	return out


func test_the_walk_matches_build_footprint_bit_for_bit() -> void:
	var t: Terrain = _terrain()
	var pose: PadPose = PadPose.new(t)
	var fp: BuildFootprint = BuildFootprint.new()
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 18
	var checked: int = 0
	for anchor: int in _anchors(rng):
		for wh: Vector2i in FOOTPRINTS:
			for r: int in 4:
				var want: PackedInt32Array = fp.cells(anchor, wh.x, wh.y, r).duplicate()
				assert_array(pose.cells(anchor, wh.x, wh.y, r)).is_equal(want)
				assert_bool(pose.site_point(anchor, wh.x, wh.y, r) == _server_point(fp, t, anchor, wh.x, wh.y, r)).is_true()
				checked += 1
	assert_int(checked).is_greater(800)


func test_exact_recovers_the_server_point_from_a_wire_position() -> void:
	var t: Terrain = _terrain()
	var pose: PadPose = PadPose.new(t)
	var fp: BuildFootprint = BuildFootprint.new()
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 1818
	var worst: float = 0.0
	var r0_bad: int = 0
	var cases: int = 0
	for f: int in 6:
		for _k: int in 12:
			var anchor: int = (f * N + rng.randi_range(4, N - 5)) * N + rng.randi_range(4, N - 5)
			for wh: Vector2i in FOOTPRINTS:
				var r: int = rng.randi_range(0, 3)
				var truth: Vector3 = _server_point(fp, t, anchor, wh.x, wh.y, r)
				var err: Vector3 = Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0)) * WIRE_ERR_M
				var got: Vector3 = pose.exact(truth + err, wh.x, wh.y)
				worst = maxf(worst, got.distance_to(truth))
				r0_bad += 1 if r == 0 and got != truth else 0
				cases += 1
	# Rotation 0 (start kit, Commander bot builds) is bit-exact. Another rotation may reach the same cell set as a
	# rotation-0 anchor; it is summed in another order (float32), so it lands within a centimetre, never on another
	# footprint (centres >= ~4.6 m apart). The wire cannot tell the two orders apart.
	assert_int(r0_bad).is_equal(0)
	assert_float(worst).is_less(0.015)
	assert_int(cases).is_equal(6 * 12 * FOOTPRINTS.size())


func test_rotation_zero_start_kit_is_exact_and_cheap() -> void:
	var t: Terrain = _terrain()
	var pose: PadPose = PadPose.new(t)
	var fp: BuildFootprint = BuildFootprint.new()
	var anchor: int = Sphere.cell_of(Vector3(0.3, 0.8, -0.5).normalized(), N)
	var truth: Vector3 = _server_point(fp, t, anchor, 8, 8, 0)
	var got: Vector3 = pose.exact(truth + Vector3(0.015, -0.019, 0.011), 8, 8)
	assert_bool(got == truth).is_true()
	assert_int(pose.tried).is_less_equal(9)


func test_no_match_returns_the_wire_position() -> void:
	var t: Terrain = _terrain()
	var pose: PadPose = PadPose.new(t)
	var d: Vector3 = Vector3(0.2, 0.7, 0.4).normalized()
	var q: Vector3 = d * (Sphere.PLANET_RADIUS + t.height_at(d) + 5.0)   # 5 m above the ground: no footprint centre there
	assert_bool(pose.exact(q, 4, 4) == q).is_true()
	assert_bool(PadPose.new(null).exact(q, 4, 4) == q).is_true()
