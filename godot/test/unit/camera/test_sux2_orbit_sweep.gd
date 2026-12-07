extends GdUnitTestSuite
## UX-02 (S-UX-2) acceptance "no flips or NaN in a 1 deg pole sweep" (06 s13) on the spike rig's Tactical and
## Commander orbit (OrbitController, UX-13): the focus steps 1 deg per frame along great circles through and
## next to the Noon Pole, at Tactical and Commander altitudes, FREE and NORTH_UP, over flat and real terrain.
## Per frame: no NaN, orthonormal basis, camera up turn < 2.5 deg, heading step < 2 deg (K3, K10).

const DT: float = 1.0 / 60.0
const ALTITUDES: Array[float] = [600.0, 1800.0, 2500.0, 6000.0, 14000.0]
const OFFSETS_DEG: Array[float] = [0.0, 0.5, 3.0]     # closest approach to the pole
const STEP_DEG: float = 1.0

var _flight: Sux2Flight                                 # owns the ground_radius Callable target


func _rig(terrain: Terrain) -> Sux2Rig:
	_flight = Sux2Flight.new()
	_flight.setup(terrain)
	var rig: Sux2Rig = Sux2Rig.new()
	rig.setup(Sux2Tuning.load_file(), _flight.def.v_cruise, _flight.def.v_dive_max, _flight.ground_radius)
	return rig


## Sweeps from 15 deg before the pole to 15 deg after along the great circle that passes `offset_deg` from it.
func _sweep(rig: Sux2Rig, alt: float, offset_deg: float, lon_deg: float, mode: OrbitController.HeadingMode) -> Sux2Metrics:
	var lon: float = deg_to_rad(lon_deg)
	var side: Vector3 = Vector3(-sin(lon), cos(lon), 0.0)            # travel direction at the closest approach
	var closest: Vector3 = Sphere.from_lat_lon(deg_to_rad(90.0 - offset_deg), lon, 1.0)
	var axis: Vector3 = closest.cross(side).normalized()
	var start: Vector3 = closest.rotated(axis, deg_to_rad(-15.0)).normalized()
	rig.start_orbit(start, alt)
	rig.orbit.set_heading_mode(mode)
	var m: Sux2Metrics = Sux2Metrics.new()
	var max_heading_step: float = 0.0
	var d: Vector3 = start
	for i: int in roundi(30.0 / STEP_DEG):
		var nd: Vector3 = d.rotated(axis, deg_to_rad(STEP_DEG)).normalized()
		var h_old: Vector3 = rig.orbit.h
		rig.orbit.set_focus(nd, OrbitMath.transport_heading(rig.orbit.h, d, nd), alt)
		rig.update(DT)
		var moved: Vector3 = OrbitMath.transport_heading(h_old, d, nd)
		max_heading_step = maxf(max_heading_step, rad_to_deg(absf(OrbitMath.heading_error(moved, rig.orbit.h, nd))))
		m.add(rig.xform, _flight.ground_radius(rig.xform.origin), DT)
		d = nd
	m.max_horizon_roll_deg = max_heading_step                    # reported as the heading step in summaries
	return m


func _check(m: Sux2Metrics, label: String) -> void:
	assert_bool(m.ok()).override_failure_message(m.summary(label)).is_true()
	assert_float(m.max_up_deg).override_failure_message(m.summary(label)).is_less(2.5)
	assert_float(m.max_horizon_roll_deg).override_failure_message(label + " heading step").is_less(2.0)


func test_one_degree_pole_sweep_flat_moon() -> void:
	var rig: Sux2Rig = _rig(Terrain.new())
	var worst: Sux2Metrics = Sux2Metrics.new()
	for alt: float in ALTITUDES:
		for off: float in OFFSETS_DEG:
			for mode: OrbitController.HeadingMode in [OrbitController.HeadingMode.FREE, OrbitController.HeadingMode.NORTH_UP]:
				var m: Sux2Metrics = _sweep(rig, alt, off, 30.0, mode)
				_check(m, "sweep alt=%d off=%.1f mode=%d" % [int(alt), off, int(mode)])
				if m.max_up_deg > worst.max_up_deg:
					worst = m
	print(worst.summary("orbit_pole_sweep_worst") + " (horizon_roll = max heading step deg)")


func test_one_degree_pole_sweep_real_terrain() -> void:
	var terrain: Terrain = Terrain.new()
	var err: Error = terrain.load_map("res://content/maps/s_world1_r6000")
	assert_int(err).is_equal(OK)
	var rig: Sux2Rig = _rig(terrain)
	for alt: float in [600.0, 2500.0, 14000.0]:
		for lon: float in [0.0, 45.0, 135.0]:
			var m: Sux2Metrics = _sweep(rig, alt, 0.0, lon, OrbitController.HeadingMode.NORTH_UP)
			_check(m, "terrain sweep alt=%d lon=%d" % [int(alt), int(lon)])
			assert_float(m.min_agl).is_greater(2.0)


func test_north_up_does_not_spin_after_the_crossing() -> void:
	var rig: Sux2Rig = _rig(Terrain.new())
	var m: Sux2Metrics = _sweep(rig, 1800.0, 0.0, 30.0, OrbitController.HeadingMode.NORTH_UP)
	assert_bool(rig.orbit.is_north_suspended()).is_true()
	for i: int in 120:
		rig.update(DT)
		m.add(rig.xform, Sphere.PLANET_RADIUS, DT)
	_check(m, "north_up hold")
