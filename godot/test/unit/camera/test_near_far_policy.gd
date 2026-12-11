extends GdUnitTestSuite
## UX-14 NearFarPolicy (06 s5.5, R0 C2-28): the default is 03's formula, orbit_alt the named alternative, far 40 km.


func test_default_is_the_03_formula_and_far_is_40_km() -> void:
	var p: NearFarPolicy = NearFarPolicy.new(CameraTuning.load_file())
	assert_int(p.kind).is_equal(NearFarPolicy.Kind.DEFAULT)
	for agl: float in [0.0, 5.0, 100.0, 1800.0, 4000.0, 14000.0]:
		var v: Vector2 = p.planes(NearFarPolicy.TIER_ANY, agl)
		assert_float(v.x).is_equal_approx(clampf(0.3 + 0.004 * agl, 0.3, 20.0), 1e-6)
		assert_float(v.x).is_equal_approx(CamMath.near_plane(agl), 1e-6)
		assert_float(v.y).is_equal(40000.0)
	assert_float(p.planes(0, 0.0).x).is_equal_approx(0.3, 1e-6)   # Chase, turret and ground cams sit at 0.3 m


func test_default_is_continuous_and_monotonic() -> void:
	var p: NearFarPolicy = NearFarPolicy.new()
	var prev: float = p.near(0.0)
	for i: int in 2000:
		var n: float = p.near(float(i) * 8.0)
		assert_float(n).is_greater_equal(prev)
		assert_float(n - prev).is_less(0.04)
		prev = n


func test_orbit_alt_is_the_named_alternative() -> void:
	var t: CameraTuning = CameraTuning.from_dict({"near_far": {"policy": "orbit_alt"}})
	var p: NearFarPolicy = NearFarPolicy.new(t)
	assert_int(p.kind).is_equal(NearFarPolicy.Kind.ORBIT_ALT)
	for agl: float in [0.0, 300.0, 1500.0, 2500.0, 9000.0]:
		assert_float(p.planes(1, agl).x).is_equal_approx(CamMath.near_plane_orbit_alt(agl), 1e-6)
	assert_float(p.planes(1, 0.0).y).is_equal(40000.0)


func test_values_come_from_camera_json_and_defaults_survive_a_missing_file() -> void:
	var t: CameraTuning = CameraTuning.from_dict({"near_far": {"near_base_m": 0.5, "near_per_m": 0.01, "near_max_m": 10.0, "far_m": 30000.0}})
	var p: NearFarPolicy = NearFarPolicy.new(t)
	assert_float(p.near(100.0)).is_equal_approx(1.5, 1e-6)
	assert_float(p.near(5000.0)).is_equal_approx(10.0, 1e-6)
	assert_float(p.planes(0, 0.0).y).is_equal(30000.0)
	var d: NearFarPolicy = NearFarPolicy.new(CameraTuning.from_dict({}))
	assert_float(d.near(1000.0)).is_equal_approx(4.3, 1e-6)
