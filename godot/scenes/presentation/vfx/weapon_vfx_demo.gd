class_name WeaponVfxDemo
extends Node3D
## ART-42 demo: a scripted volley (slugs, a rocket, a rail slug) drawn by `ProjectilePools.sync`, with
## `WeaponVfxDriver` spawning muzzle, rocket flame and rail beam from the same ids. Args after `--`:
## `--frames=N` (default 90), `--shot=<png>`. Not shipped; screenshot only.

const GROUND_M: float = 600.0
const DT: float = 1.0 / 60.0
const SLUG: int = 0
const ROCKET: int = 1
const RAIL: int = 2

var frames_target: int = 90
var shot_path: String = ""

var _pool: VfxPool
var _projectiles: ProjectilePools
var _driver: WeaponVfxDriver
var _view: DemoView = DemoView.new()
var _frame: int = 0
var _next_id: int = 0
var _live: PackedInt32Array = PackedInt32Array()


class DemoView extends SimView:
	var p: Dictionary[int, Vector3] = {}
	var v: Dictionary[int, Vector3] = {}
	var d: Dictionary[int, int] = {}

	func pos(id: int) -> Vector3:
		return p.get(id, Vector3.ZERO)

	func vel(id: int) -> Vector3:
		return v.get(id, Vector3.ZERO)

	func def_id(id: int) -> int:
		return d.get(id, -1)


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--frames="):
			frames_target = int(arg.substr(9))
		elif arg.begins_with("--shot="):
			shot_path = arg.substr(7)
	MoonLight.ensure_globals()
	var sun: DirectionalLight3D = MoonLight.make_sun()
	add_child(sun)
	MoonLight.set_sun_dir(Vector3(0.3, -0.5, 0.8).normalized(), sun)
	var we: WorldEnvironment = WorldEnvironment.new()
	we.environment = MoonLight.make_environment()
	add_child(we)
	var cam: Camera3D = Camera3D.new()
	cam.far = GROUND_M * 4.0
	add_child(cam)
	cam.global_position = Vector3(0.0, -90.0, Sphere.PLANET_RADIUS + 40.0)
	cam.look_at(Vector3(0.0, 0.0, Sphere.PLANET_RADIUS + 20.0), Vector3.BACK)
	cam.make_current()
	_pool = VfxPool.new()
	add_child(_pool)
	_pool.setup(256)
	_projectiles = ProjectilePools.new()
	add_child(_projectiles)
	_projectiles.setup(64)
	var defs: Array[ProjectileDef] = []
	for n: String in ["slug_light", "rocket", "rail_slug"]:
		var pd: ProjectileDef = ProjectileDef.new()
		pd.id = StringName(n)
		defs.append(pd)
	_driver = WeaponVfxDriver.new(WeaponVfx.new(_pool))
	_driver.setup(defs)
	_projectiles.weapon_driver = _driver


func _spawn(kind: int, at: Vector3, vel: Vector3) -> void:
	_next_id += 1
	var id: int = EntityId.make(4096 + _next_id, 1)
	_view.p[id] = at
	_view.v[id] = vel
	_view.d[id] = DefRanges.PROJECTILE_BASE + kind
	var _a: bool = _live.push_back(id)


func _process(_delta: float) -> void:
	_frame += 1
	var base: Vector3 = Vector3(0.0, 0.0, Sphere.PLANET_RADIUS + 20.0)
	if _frame % 6 == 1:
		_spawn(SLUG, base + Vector3(-60.0, 0.0, float(_frame % 12)), Vector3.RIGHT * 420.0)
	if _frame == 10:
		_spawn(ROCKET, base + Vector3(-50.0, 0.0, 12.0), Vector3.RIGHT * 250.0)
		_spawn(RAIL, base + Vector3(-60.0, 0.0, -12.0), Vector3.RIGHT * 1500.0)
	if _frame % 30 == 5:
		var _ok: bool = _driver.local_fire(base + Vector3(-60.0, 0.0, 6.0), Vector3.RIGHT)
	for id: int in _live:
		_view.p[id] = _view.p[id] + _view.v[id] * DT
	_projectiles.sync(_view, _live)
	_pool.update(DT)
	if _frame >= frames_target:
		if not shot_path.is_empty():
			var _e: Error = get_viewport().get_texture().get_image().save_png(shot_path)
		get_tree().quit(0)
