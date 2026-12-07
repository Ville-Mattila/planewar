class_name VfxStress
extends Node3D
## ART-16 stress scene: a flat ground patch on the moon surface with set A effects spawned at a steady rate so the
## pools sit at their caps (2,000 particle quads, 200 debris chunks, 256 scorch quads). Args after `--`:
## `--frames=N` (print timing and quit; default 240), `--fx=0|1|2` (0 = same scene, no effects: the baseline; 2 = A/B in one run: first half off, second half on),
## `--tier=low|medium|high` (quad cap 500 / 1,000 / 2,000), `--shot=<png>`. Not shipped; measurement only.

const WARMUP_FRAMES: int = 60
const SPAWNS_PER_FRAME: int = 12
const PATCH_M: float = 120.0
const GROUND_M: float = 600.0
const QUAD_CAPS: Dictionary = {"low": 500, "medium": 1000, "high": 2000}
const SET_A: Array[StringName] = [&"vfx_muzzle_flash", &"vfx_hit_spark", &"vfx_flak_burst", &"vfx_bomb_impact_s",
	&"vfx_rocket_flame", &"vfx_explosion_ship", &"vfx_bomb_impact_l", &"vfx_dust_plume"]

var frames_target: int = 240
var fx_on: bool = true
var tier: String = "high"
var shot_path: String = ""

var _pool: VfxPool
var _debris: DebrisPool
var _decals: DecalPool
var _weapons: WeaponVfx
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _frame: int = 0
var _frame_ms: PackedFloat32Array = PackedFloat32Array()
var _off_ms: PackedFloat32Array = PackedFloat32Array()
var _on_ms: PackedFloat32Array = PackedFloat32Array()
var _ab: bool = false
var _peak_quads: int = 0
var _peak_debris: int = 0


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--frames="):
			frames_target = int(arg.substr(9))
		elif arg.begins_with("--fx="):
			fx_on = arg.substr(5) != "0"
			_ab = arg.substr(5) == "2"
		elif arg.begins_with("--tier="):
			tier = arg.substr(7)
		elif arg.begins_with("--shot="):
			shot_path = arg.substr(7)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	_rng.seed = 16
	_build_world()
	_pool = VfxPool.new()
	add_child(_pool)
	_pool.setup(256)
	_pool.quad_cap = QUAD_CAPS.get(tier, 2000)
	_debris = DebrisPool.new()
	add_child(_debris)
	_debris.setup()
	_decals = DecalPool.new()
	add_child(_decals)
	_decals.setup_decals()
	_weapons = WeaponVfx.new(_pool)


func _build_world() -> void:
	MoonLight.ensure_globals()
	var sun: DirectionalLight3D = MoonLight.make_sun()
	add_child(sun)
	MoonLight.set_sun_dir(Vector3(0.3, -0.5, 0.8).normalized(), sun)
	var we: WorldEnvironment = WorldEnvironment.new()
	we.environment = MoonLight.make_environment()
	add_child(we)
	var ground: MeshInstance3D = MeshInstance3D.new()
	var plane: PlaneMesh = PlaneMesh.new()
	plane.size = Vector2(GROUND_M, GROUND_M)
	ground.mesh = plane
	var gm: StandardMaterial3D = StandardMaterial3D.new()
	gm.albedo_color = Color(0.42, 0.4, 0.38)
	ground.material_override = gm
	ground.basis = Basis(Vector3.RIGHT, Vector3.BACK, Vector3.DOWN)   # plane normal +Z, the surface up
	ground.position = Vector3(0.0, 0.0, Sphere.PLANET_RADIUS)
	add_child(ground)
	var cam: Camera3D = Camera3D.new()
	cam.far = GROUND_M * 4.0
	add_child(cam)
	cam.global_position = Vector3(0.0, -PATCH_M * 1.3, Sphere.PLANET_RADIUS + PATCH_M * 0.5)
	cam.look_at(Vector3(0.0, 0.0, Sphere.PLANET_RADIUS + 10.0), Vector3.BACK)
	cam.make_current()


func _spot() -> Vector3:
	return Vector3(_rng.randf_range(-PATCH_M, PATCH_M) * 0.5, _rng.randf_range(-PATCH_M, PATCH_M) * 0.5, Sphere.PLANET_RADIUS)


func _spawn_wave() -> void:
	for i: int in SPAWNS_PER_FRAME:
		var at: Vector3 = _spot()
		var id: StringName = SET_A[_rng.randi() % SET_A.size()]
		match id:
			&"vfx_muzzle_flash":
				var _m: bool = _weapons.muzzle(at + Vector3(0.0, 0.0, 8.0), Vector3.RIGHT)
			&"vfx_rocket_flame":
				var _r: bool = _weapons.rocket_flame(at + Vector3(0.0, 0.0, 10.0), Vector3.BACK)
			&"vfx_flak_burst":
				var _f: bool = _weapons.flak_burst(at + Vector3(0.0, 0.0, 25.0))
			&"vfx_bomb_impact_s", &"vfx_bomb_impact_l":
				var _b: bool = _pool.spawn(id, at, 1.0, Vector3.BACK)
				_decals.add(at, Vector3.BACK, VfxRouter.SCORCH_RADIUS_M)
				_debris.burst(at, Vector3.BACK, VfxRouter.DEBRIS_BOMB)
			_:
				var _s: bool = _pool.spawn(id, at + Vector3(0.0, 0.0, 6.0), 1.0, Vector3.BACK)
	if _frame % 20 == 0:
		var _rb: bool = _weapons.rail_beam(_spot() + Vector3(0.0, 0.0, 12.0), _spot() + Vector3(0.0, 0.0, 12.0))


func _process(delta: float) -> void:
	_frame += 1
	var t0: int = Time.get_ticks_usec()
	if _ab:
		fx_on = _frame > ((frames_target + WARMUP_FRAMES) >> 1)
		if _frame == ((frames_target + WARMUP_FRAMES) >> 1) + 1:
			_pool.clear()
	if fx_on:
		_spawn_wave()
		_pool.update(delta)
		_debris.update(delta)
		_decals.update(delta)
		_peak_quads = maxi(_peak_quads, _pool.live_quads())
		_peak_debris = maxi(_peak_debris, _debris.live_count())
	var update_ms: float = float(Time.get_ticks_usec() - t0) / 1000.0
	if _frame > WARMUP_FRAMES:
		var _a: bool = _frame_ms.push_back(delta * 1000.0)
		var _b: bool = _frame_ms.push_back(update_ms)
		var _c: bool = (_on_ms if fx_on else _off_ms).push_back(delta * 1000.0)
	if _frame >= frames_target:
		_finish()


func _finish() -> void:
	var frame: PackedFloat32Array = PackedFloat32Array()
	var upd: PackedFloat32Array = PackedFloat32Array()
	for i: int in _frame_ms.size():
		var _p: bool = (frame if i % 2 == 0 else upd).push_back(_frame_ms[i])
	frame.sort()
	upd.sort()
	var n: int = frame.size()
	if n > 0:
		print("VFX_STRESS tier=%s fx=%d frames=%d frame_ms_p50=%.3f p95=%.3f cpu_update_ms_p50=%.3f p95=%.3f peak_quads=%d/%d peak_debris=%d dropped=%d draws=%d" % [
			tier, int(fx_on), n, frame[n >> 1], frame[int(float(n - 1) * 0.95)], upd[n >> 1], upd[int(float(n - 1) * 0.95)],
			_peak_quads, _pool.quad_cap, _peak_debris, _pool.dropped,
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)])
	if _ab and not _off_ms.is_empty() and not _on_ms.is_empty():
		_off_ms.sort()
		_on_ms.sort()
		print("VFX_STRESS_AB off_p50=%.3f on_p50=%.3f delta_p50=%.3f off_p95=%.3f on_p95=%.3f delta_p95=%.3f" % [
			_off_ms[_off_ms.size() >> 1], _on_ms[_on_ms.size() >> 1], _on_ms[_on_ms.size() >> 1] - _off_ms[_off_ms.size() >> 1],
			_off_ms[int(float(_off_ms.size() - 1) * 0.95)], _on_ms[int(float(_on_ms.size() - 1) * 0.95)],
			_on_ms[int(float(_on_ms.size() - 1) * 0.95)] - _off_ms[int(float(_off_ms.size() - 1) * 0.95)]])
	if not shot_path.is_empty():
		var _e: Error = get_viewport().get_texture().get_image().save_png(shot_path)
	get_tree().quit(0)
