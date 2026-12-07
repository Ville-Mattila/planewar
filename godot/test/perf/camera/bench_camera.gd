class_name BenchCamera
extends SceneTree
## UX-02 camera micro-benchmark (camera/MODULE.md "Performance budget": OrbitMath.pose and CamMath.crit_damp
## well under 10 us each on PC-mid). Report only, no gate (03 s12.1). Also times the spike rig per frame in
## Chase (Dart loop) and in Tactical with a live transition, on the flat moon and on s_world1_r6000, and (UX-11)
## ChaseController.follow + update alone on the cradle map in a terrain-hugging run (clearance sampling live).
## godot --headless --path godot -s res://test/perf/camera/bench_camera.gd [-- --n=20000]

func _initialize() -> void:
	var n: int = 20000
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--n="):
			n = int(arg.substr(4))
	_bench_math(n)
	_bench_rig(Terrain.new(), "flat")
	var t: Terrain = Terrain.new()
	if t.load_map("res://content/maps/s_world1_r6000") == OK:
		_bench_rig(t, "s_world1_r6000")
	var cradle: Terrain = Terrain.new()
	if cradle.load_map("res://content/maps/cradle") == OK:
		_bench_chase(cradle, "cradle")
	quit(0)


func _bench_math(n: int) -> void:
	var d: Vector3 = Vector3(0.3, 0.4, 0.866).normalized()
	var h: Vector3 = OrbitMath.north_heading(d)
	var acc: Vector3 = Vector3.ZERO
	var t0: int = Time.get_ticks_usec()
	for i: int in n:
		acc += OrbitMath.pose(d, h, Sphere.PLANET_RADIUS, 1800.0 + float(i & 7), 0.8).origin
	var pose_us: float = float(Time.get_ticks_usec() - t0) / float(n)
	t0 = Time.get_ticks_usec()
	var x: Vector3 = Vector3(10, 2, 3)
	var v: Vector3 = Vector3.ZERO
	for i: int in n:
		var r: PackedVector3Array = CamMath.crit_damp(x, v, Vector3.ZERO, 12.0, 1.0 / 60.0)
		x = r[0] + Vector3(0.01, 0, 0)
		v = r[1]
	var damp_us: float = float(Time.get_ticks_usec() - t0) / float(n)
	t0 = Time.get_ticks_usec()
	var u: Vector3 = Vector3.UP
	for i: int in n:
		u = CamMath.roll_toward(u, Vector3.DOWN if (i & 64) == 0 else Vector3.UP, Vector3.FORWARD, 0.08, 1.0)
	var roll_us: float = float(Time.get_ticks_usec() - t0) / float(n)
	print("BENCH_CAMERA math n=%d pose_us=%.3f crit_damp_us=%.3f roll_toward_us=%.3f (sink %.1f %.1f)" % [
		n, pose_us, damp_us, roll_us, acc.length() * 0.0, u.x * 0.0])


func _bench_rig(terrain: Terrain, label: String) -> void:
	var flight: Sux2Flight = Sux2Flight.new()
	flight.setup(terrain)
	var rig: Sux2Rig = Sux2Rig.new()
	rig.setup(Sux2Tuning.load_file(), flight.def.v_cruise, flight.def.v_dive_max, flight.ground_radius)
	var dir: Vector3 = Sphere.from_lat_lon(deg_to_rad(40.0), deg_to_rad(20.0), 1.0)
	flight.spawn(dir, 400.0, Sphere.tangent_frame(dir).y, 110.0)
	flight.input.thrust = 0.8
	flight.input.pitch = 1.0
	rig.set_ship(flight.p, flight.fwd, flight.up, flight.v, false)
	rig.start_chase()
	var chase_us: PackedFloat32Array = _frames(flight, rig, 600)
	flight.input.pitch = 0.0
	rig.release()
	var orbit_us: PackedFloat32Array = _frames(flight, rig, 600)
	print("BENCH_CAMERA rig terrain=%s chase_us_p50=%.1f p95=%.1f orbit+transition_us_p50=%.1f p95=%.1f" % [
		label, _pct(chase_us, 0.5), _pct(chase_us, 0.95), _pct(orbit_us, 0.5), _pct(orbit_us, 0.95)])


func _bench_chase(terrain: Terrain, label: String) -> void:
	var flight: Sux2Flight = Sux2Flight.new()
	flight.setup(terrain)
	var chase: ChaseController = ChaseController.new(CameraTuning.load_file())
	chase.set_ship(flight.def.v_cruise, flight.def.v_dive_max, flight.def.presentation.raw)
	chase.ground_radius = flight.ground_radius
	var dir: Vector3 = Sphere.from_lat_lon(deg_to_rad(15.0), deg_to_rad(30.0), 1.0)
	flight.spawn(dir, 12.0, Sphere.tangent_frame(dir).y, 110.0)
	flight.input.thrust = 1.0
	var out: PackedFloat32Array = PackedFloat32Array()
	for i: int in 1800:
		var n: Vector3 = flight.state.p.normalized()
		var ahead: float = flight.ground_radius((flight.state.p + flight.state.v).normalized())
		flight.input.pitch = clampf((maxf(ahead, flight.ground_radius(n)) + 12.0 - flight.state.p.length()) * 0.05
				- flight.state.v.dot(n) * 0.05, -1.0, 1.0)
		flight.advance(1.0 / 60.0)
		var t0: int = Time.get_ticks_usec()
		chase.follow(flight.p, flight.fwd, flight.up, flight.v, flight.boosting())
		chase.update(1.0 / 60.0)
		var _a: bool = out.push_back(float(Time.get_ticks_usec() - t0))
	print("BENCH_CAMERA chase_controller terrain=%s frames=%d us_p50=%.1f p95=%.1f max=%.1f" % [
		label, out.size(), _pct(out, 0.5), _pct(out, 0.95), _pct(out, 1.0)])


func _frames(flight: Sux2Flight, rig: Sux2Rig, n: int) -> PackedFloat32Array:
	var out: PackedFloat32Array = PackedFloat32Array()
	for i: int in n:
		flight.advance(1.0 / 60.0)
		rig.set_ship(flight.p, flight.fwd, flight.up, flight.v, false)
		var t0: int = Time.get_ticks_usec()
		rig.update(1.0 / 60.0)
		var _a: bool = out.push_back(float(Time.get_ticks_usec() - t0))
	return out


static func _pct(a: PackedFloat32Array, p: float) -> float:
	var s: PackedFloat32Array = a.duplicate()
	s.sort()
	return s[clampi(int(float(s.size() - 1) * p), 0, s.size() - 1)]
