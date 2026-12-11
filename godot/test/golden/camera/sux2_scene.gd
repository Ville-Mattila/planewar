class_name Sux2Scene extends Node3D
## UX-02 (S-UX-2) flyable rating scene: a real Dart (Kinematics, content defs) over s_world1_r6000 on the planet
## renderer, watched by the spike rig (Chase / Tactical / Commander + every 06 s5.4 transition) with camera.json
## values and the default NearFarPolicy. For the owner's 15-minute discomfort rating (0-3) on PC-mid; not shipped.
## Keys (06 s2 KBM defaults where they exist): flight W thrust, S brake, mouse pitch/roll, Q/E yaw, Shift boost,
## Space flip; R release (Chase) / possess (orbit); Tab peek (Chase) / Tactical-Commander snap (orbit); orbit
## WASD pan, wheel zoom, Q/E rotate, H home, J alert jump (cycles 30 deg, over the pole, 120 deg, antipode),
## P pole sweep on/off, N north-up on/off, V follow ship; K possess variant A (fixed 0.5 s) / B (turn floor,
## <= 0.8 s; R0 A-177 A/B switch); M reduced motion, F1 HUD, Esc quit. Gamepad: LS/RT/LB/RB
## flight, D-pad Down release, Y possess, View peek/snap, RB alert jump, L3 home, LS pan, RT/LT zoom.
## Throttle is the KBM LEVER mode (W/S step 25 %, sticky) so a 15-minute session needs no held key.
## Args after `--`: `--tier=low|medium|high`, `--map=<id>`, `--script=tour` (Sux2Tour: loop, inverted pass, peek,
## release, snap, polar jump, pole sweep, home, possess), `--frames=N`, `--shot=<png>` (at exit, or at
## `--shot-at=<s>`), `--reduced`. Prints SUX2_SCENE (frame ms, rig us, metrics) on exit.

const TIERS: String = "res://content/defs/quality_tiers.json"
const MOUSE_PX_SCALE: float = 1.0

var flight: Sux2Flight = Sux2Flight.new()
var rig: Sux2Rig = Sux2Rig.new()
var metrics: Sux2Metrics = Sux2Metrics.new()
var renderer: PlanetRenderer
var cam: Camera3D
var terrain: Terrain
var _ship: MeshInstance3D
var _label: Label
var _fade: ColorRect
var _kbm: KbmFlightMapper = KbmFlightMapper.new()
var _pad: GamepadFlightMapper = GamepadFlightMapper.new()
var _tier: String = "high"
var _map: String = "s_world1_r6000"
var _script: String = ""
var _frames_target: int = 0
var _shot: String = ""
var _frame: int = 0
var _clock: float = 0.0
var _home: Vector3 = Vector3.RIGHT
var _alerts: int = 0
var _pole_sweep: bool = false
var _rig_us: PackedFloat32Array = PackedFloat32Array()
var _ft: PackedFloat32Array = PackedFloat32Array()
var _prev_pad: int = 0
var _shot_at: float = -1.0


func _ready() -> void:
	_parse_args()
	terrain = Terrain.new()
	if terrain.load_map("res://content/maps/" + _map) != OK:
		push_error("sux2_scene: map %s failed to load" % _map)
	flight.setup(terrain)
	_kbm.throttle_mode = KbmFlightMapper.ThrottleMode.LEVER
	_world()
	rig.setup(Sux2Tuning.load_file(), flight.def.v_cruise, flight.def.v_dive_max, flight.ground_radius)
	rig.set_reduced_motion(OS.get_cmdline_user_args().has("--reduced"))
	_home = Sphere.from_lat_lon(deg_to_rad(45.0), deg_to_rad(Sphere.SLOT_LON0_DEG), 1.0)
	flight.spawn(_home, 300.0, Sphere.tangent_frame(_home).y, flight.def.v_cruise)
	flight.input.thrust = 0.7
	rig.set_ship(flight.p, flight.fwd, flight.up, flight.v, false)
	rig.start_chase()
	if _script.is_empty() and DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _parse_args() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--tier="):
			_tier = arg.substr(7)
		elif arg.begins_with("--map="):
			_map = arg.substr(6)
		elif arg.begins_with("--script="):
			_script = arg.substr(9)
		elif arg.begins_with("--frames="):
			_frames_target = int(arg.substr(9))
		elif arg.begins_with("--shot="):
			_shot = arg.substr(7)
		elif arg.begins_with("--shot-at="):
			_shot_at = float(arg.substr(10))


func _world() -> void:
	MoonLight.ensure_globals()
	var sun: DirectionalLight3D = MoonLight.make_sun()
	add_child(sun)
	MoonLight.set_sun_dir(MoonLight.DEFAULT_SUN_DIR, sun)
	var we: WorldEnvironment = WorldEnvironment.new()
	we.environment = MoonLight.make_environment()
	SkyMoon.apply(we.environment)
	add_child(we)
	cam = Camera3D.new()
	cam.far = CamMath.FAR_PLANE
	add_child(cam)
	cam.make_current()
	renderer = PlanetRenderer.new()
	add_child(renderer)
	renderer.setup(terrain, _config())
	renderer.camera = cam
	_ship = MeshInstance3D.new()
	_ship.mesh = PlaceholderMeshes.mesh_for(DefRanges.K_SHIP)
	var mat: ShaderMaterial = MoonLight.unit_material()
	mat.set_shader_parameter(&"team_index", 1)
	mat.set_shader_parameter(&"team_color", Color("#4C64ED"))
	_ship.material_override = mat
	add_child(_ship)
	var layer: CanvasLayer = CanvasLayer.new()
	_fade = ColorRect.new()
	_fade.color = Color(0, 0, 0, 0)
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_fade)
	_label = Label.new()
	_label.position = Vector2(8, 8)
	layer.add_child(_label)
	add_child(layer)


func _config() -> PlanetTierConfig:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(TIERS))
	if data is Dictionary:
		var d: Dictionary = data
		var list: Array = d.get("quality_tiers", [])
		for e: Variant in list:
			var t: Dictionary = e
			if str(t.get("id", "")) == _tier:
				return PlanetTierConfig.from_dict(t)
	return PlanetTierConfig.new()


func _unhandled_input(event: InputEvent) -> void:
	var mm: InputEventMouseMotion = event as InputEventMouseMotion
	if mm != null and rig.tier == Sux2Rig.Tier.CHASE and not rig.peeking:
		_kbm.add_mouse_motion(mm.relative * MOUSE_PX_SCALE)
	var mb: InputEventMouseButton = event as InputEventMouseButton
	if mb != null and mb.pressed and rig.tier != Sux2Rig.Tier.CHASE:
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			rig.orbit.zoom(0.15)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			rig.orbit.zoom(-0.15)
	var k: InputEventKey = event as InputEventKey
	if k != null and k.pressed and not k.echo:
		_key(k.physical_keycode)


func _key(code: Key) -> void:
	var orbit_tier: bool = rig.tier != Sux2Rig.Tier.CHASE
	match code:
		KEY_ESCAPE:
			_finish()
		KEY_R:
			if orbit_tier:
				rig.possess()
			else:
				rig.release()
		KEY_TAB:
			if orbit_tier:
				_snap()
			else:
				rig.peek(not rig.peeking)
		KEY_H:
			rig.home(_home)
		KEY_J:
			_alert_jump()
		KEY_P:
			_pole_sweep = not _pole_sweep
		KEY_N:
			var north: bool = rig.orbit.mode == OrbitController.HeadingMode.NORTH_UP
			rig.orbit.set_heading_mode(OrbitController.HeadingMode.FREE if north else OrbitController.HeadingMode.NORTH_UP)
		KEY_V:
			rig.orbit.follow(flight.p.normalized(), not rig.orbit.is_following())
		KEY_M:
			rig.set_reduced_motion(not rig.tr.reduced)
		KEY_K:
			rig.tr.possess_turn_floor = not rig.tr.possess_turn_floor
		KEY_F1:
			_label.visible = not _label.visible
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if (rig.tier == Sux2Rig.Tier.CHASE and _script.is_empty()) else Input.MOUSE_MODE_VISIBLE


func _snap() -> void:
	rig.snap(6000.0 if rig.tier == Sux2Rig.Tier.TACTICAL else 900.0)


## Alert jumps cycle: 30 deg, across the Noon Pole, 120 deg, antipode of the current focus.
func _alert_jump() -> void:
	var d: Vector3 = rig.orbit.d_f
	var east: Vector3 = Sphere.tangent_frame(d).x
	var targets: Array[Vector3] = [d.rotated(d.cross(east).normalized(), deg_to_rad(30.0)),
		Sphere.from_lat_lon(deg_to_rad(70.0), Sphere.lat_lon(d).y + PI, 1.0),
		d.rotated(d.cross(east).normalized(), deg_to_rad(120.0)), -d]
	rig.jump(targets[_alerts % targets.size()])
	_alerts += 1


func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.1)
	_clock += dt
	if not _script.is_empty():
		Sux2Tour.drive(self, _clock)
		if rig.tier != Sux2Rig.Tier.CHASE or rig.peeking:
			_autopilot()
		if has_meta(&"tour_pole") and get_meta(&"tour_pole") == true:
			rig.orbit.pan_velocity(Vector2(0.0, 1.0), dt)
	elif rig.tier == Sux2Rig.Tier.CHASE and not rig.peeking:
		_pilot(dt)
	else:
		_autopilot()
		_orbit_controls(dt)
	flight.advance(dt)
	rig.set_ship(flight.p, flight.fwd, flight.up, flight.v, flight.boosting())
	var t0: int = Time.get_ticks_usec()
	rig.update(dt)
	var _a: bool = _rig_us.push_back(float(Time.get_ticks_usec() - t0))
	_apply_camera()
	var fast0: int = metrics.fast_frames
	metrics.add(rig.xform, flight.ground_radius(rig.xform.origin), dt if not rig.tr.reduced else 0.0)
	if metrics.fast_frames > fast0:
		print("SUX2_FAST t=%.2f tier=%s peek=%s transition=%s turn_deg=%.0f T=%.2f rot_deg=%.1f" % [_clock, Sux2Rig.Tier.keys()[rig.tier],
			rig.peeking, TransitionPlayer.Kind.keys()[rig.tr.kind] if rig.tr.is_active() else "-", rad_to_deg(rig.tr.turn),
			rig.tr.duration, metrics.last_rot_deg])
	_frame += 1
	if _frame > 30:
		var _b: bool = _ft.push_back(delta * 1000.0)
	_hud()
	if _shot_at >= 0.0 and _clock >= _shot_at and not _shot.is_empty():
		var _e: Error = get_viewport().get_texture().get_image().save_png(_shot)
		_shot_at = -1.0
		_shot = ""
	if _frames_target > 0 and _frame >= _frames_target:
		_finish()


func _pilot(dt: float) -> void:
	var raw: PilotInput = _kbm.sample(dt)
	var pad: PilotInput = _pad.sample(dt)
	var use_pad: bool = absf(pad.pitch) + absf(pad.roll) + absf(pad.yaw) > 0.05
	var src: PilotInput = pad if use_pad else raw
	flight.input.pitch = src.pitch
	flight.input.roll = src.roll
	flight.input.yaw = src.yaw
	flight.input.thrust = maxf(raw.thrust, pad.thrust)
	flight.input.buttons = (pad.buttons | raw.buttons) & ~PilotInput.RELEASE
	var edge: int = _pad_edge()
	if (raw.buttons | pad.buttons) & PilotInput.RELEASE != 0:
		rig.release()
	elif edge & 2 != 0:
		rig.peek(not rig.peeking)


## Released ship: hold thrust, roll level, ease the nose to the horizon (the autopilot stand-in).
func _autopilot() -> void:
	var n: Vector3 = flight.p.normalized()
	var bank: float = CamMath.bank_angle(Basis(flight.fwd.cross(flight.up), flight.up, -flight.fwd), n)
	var pitch: float = asin(clampf(flight.fwd.dot(n), -1.0, 1.0))
	flight.input.roll = clampf(-bank / deg_to_rad(40.0), -1.0, 1.0)
	flight.input.pitch = clampf(-pitch / deg_to_rad(30.0), -1.0, 1.0) if absf(bank) < deg_to_rad(60.0) else 0.0
	flight.input.yaw = 0.0
	flight.input.thrust = 0.7
	flight.input.buttons = 0


func _orbit_controls(dt: float) -> void:
	var v: Vector2 = Vector2(_axis(KEY_D, KEY_A), _axis(KEY_W, KEY_S))
	v += Vector2(Input.get_joy_axis(0, JOY_AXIS_LEFT_X), -Input.get_joy_axis(0, JOY_AXIS_LEFT_Y))
	if v.length() > 0.15:
		rig.orbit.pan_velocity(v, dt)
	var rot: float = _axis(KEY_E, KEY_Q)
	if rot != 0.0:
		rig.orbit.rotate_heading(-rot * dt * 1.2)
	var z: float = Input.get_joy_axis(0, JOY_AXIS_TRIGGER_RIGHT) - Input.get_joy_axis(0, JOY_AXIS_TRIGGER_LEFT)
	if absf(z) > 0.1:
		rig.orbit.zoom(z * dt * 1.5)
	if _pole_sweep:
		rig.orbit.pan_velocity(Vector2(0.0, 1.0), dt)
	var edge: int = _pad_edge()
	if edge & 1 != 0:
		rig.possess()
	elif edge & 2 != 0:
		_snap()
	elif edge & 4 != 0:
		_alert_jump()
	elif edge & 8 != 0:
		rig.home(_home)


## Press edges of Y (1), View (2), RB (4), L3 (8) on pad 0.
func _pad_edge() -> int:
	var now: int = _pad_buttons()
	var edge: int = now & ~_prev_pad
	_prev_pad = now
	return edge


static func _pad_buttons() -> int:
	return (1 if Input.is_joy_button_pressed(0, JOY_BUTTON_Y) else 0) | (2 if Input.is_joy_button_pressed(0, JOY_BUTTON_BACK) else 0) \
		| (4 if Input.is_joy_button_pressed(0, JOY_BUTTON_RIGHT_SHOULDER) else 0) | (8 if Input.is_joy_button_pressed(0, JOY_BUTTON_LEFT_STICK) else 0)


static func _axis(pos: Key, neg: Key) -> float:
	return (1.0 if Input.is_physical_key_pressed(pos) else 0.0) - (1.0 if Input.is_physical_key_pressed(neg) else 0.0)


func _apply_camera() -> void:
	cam.global_transform = rig.xform
	cam.fov = rig.fov
	cam.near = rig.near
	_fade.color = Color(0, 0, 0, rig.fade)
	var b: Basis = Basis(flight.fwd.cross(flight.up), flight.up, -flight.fwd)
	_ship.global_transform = Transform3D(b.scaled_local(Vector3.ONE * flight.def.bounding_radius), flight.p)


func _hud() -> void:
	if not _label.visible:
		return
	var ll: Vector2 = Sphere.lat_lon(flight.p)
	_label.text = "S-UX-2  tier %s%s  %s  possess %s (K)  fps %d  rig %.0f us\nship %.0f m/s  AGL %.0f m  lat %.1f lon %.1f  cam near %.2f fov %.0f\nflips %d  fast %d  max roll %.0f deg/s  max turn %.0f deg/s  NaN %d\n%s" % [
		Sux2Rig.Tier.keys()[rig.tier], " +peek" if rig.peeking else "", "REDUCED" if rig.tr.reduced else "",
		_possess_label(), Engine.get_frames_per_second(),
		_rig_us[_rig_us.size() - 1] if not _rig_us.is_empty() else 0.0, flight.v.length(),
		flight.p.length() - flight.ground_radius(flight.p), rad_to_deg(ll.x), rad_to_deg(ll.y), cam.near, cam.fov,
		metrics.flips, metrics.fast_frames, metrics.max_roll_dps, metrics.max_rot_dps, metrics.nan_frames,
		"R release  Tab peek  mouse fly" if rig.tier == Sux2Rig.Tier.CHASE else "R possess  Tab snap  J jump  H home  P pole sweep  N north-up  WASD/wheel"]


func _finish() -> void:
	print("SUX2_SCENE tier=%s possess=%s frames=%d frame_ms_p50=%.2f p95=%.2f rig_us_p50=%.1f p95=%.1f max=%.1f %s" % [
		_tier, _possess_label(), _frame, _pct(_ft, 0.5), _pct(_ft, 0.95), _pct(_rig_us, 0.5), _pct(_rig_us, 0.95), _pct(_rig_us, 1.0),
		metrics.summary("scene")])
	if not _shot.is_empty():
		var _e: Error = get_viewport().get_texture().get_image().save_png(_shot)
	get_tree().quit(0 if metrics.ok() else 1)


## R0 A-177 A/B variant: B = possess stretched to the turn-rate floor (<= 0.8 s), A = 01's fixed 0.5 s.
func _possess_label() -> String:
	return "B_floor" if rig.tr.possess_turn_floor else "A_fixed"


static func _pct(a: PackedFloat32Array, p: float) -> float:
	if a.is_empty():
		return 0.0
	var s: PackedFloat32Array = a.duplicate()
	s.sort()
	return s[clampi(int(float(s.size() - 1) * p), 0, s.size() - 1)]
