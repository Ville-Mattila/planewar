class_name VfxSetBDemo
extends Node3D
## ART-17 demo: smoke puffs from a damaged ship, a shield dome with a ripple, a dock beam, a tether with sway, a
## hovering ship raising dust, a build scaffold and an explosion. Args after `--`: `--frames=N` (default 90),
## `--reduced` (reduced motion), `--inside` (camera inside the dome), `--shot=<png>`. Not shipped; screenshot only.

const DT: float = 1.0 / 60.0
const GROUND: float = Sphere.PLANET_RADIUS

var frames_target: int = 90
var shot_path: String = ""
var reduced: bool = false
var inside: bool = false

var _pool: VfxPool
var _router: VfxRouter
var _set: VfxSetB
var _view: DemoView = DemoView.new()
var _frame: int = 0
var _cam: Camera3D
var _ships: PackedInt32Array = PackedInt32Array()
var _structs: PackedInt32Array = PackedInt32Array()
var _wrecks: PackedInt32Array = PackedInt32Array()
var _hauler: int = 0


class DemoView extends SimView:
	var p: Dictionary[int, Vector3] = {}
	var hp: Dictionary[int, float] = {}
	var dk: Dictionary[int, int] = {}
	var lk: Dictionary[int, int] = {}
	var fl: Dictionary[int, int] = {}
	var sp: Dictionary[int, Vector3] = {}
	var b: Dictionary[int, Basis] = {}

	func alive(id: int) -> bool:
		return p.has(id)

	func pos(id: int) -> Vector3:
		return p.get(id, Vector3.ZERO)

	func hp01(id: int) -> float:
		return hp.get(id, 1.0)

	func dock_state(id: int) -> int:
		return dk.get(id, 0)

	func link(id: int) -> int:
		return lk.get(id, 0)

	func flags(id: int) -> int:
		return fl.get(id, 0)

	func radius(_id: int) -> float:
		return 8.0

	func service_progress(id: int) -> Vector3:
		return sp.get(id, Vector3.ONE)

	func basis(id: int) -> Basis:
		return b.get(id, Basis.IDENTITY)


func _add(slot: int, at: Vector3, hp: float = 1.0) -> int:
	var id: int = EntityId.make(slot, 1)
	_view.p[id] = at
	_view.hp[id] = hp
	return id


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--frames="):
			frames_target = int(arg.substr(9))
		elif arg.begins_with("--shot="):
			shot_path = arg.substr(7)
		elif arg == "--reduced":
			reduced = true
		elif arg == "--inside":
			inside = true
	MoonLight.ensure_globals()
	var sun: DirectionalLight3D = MoonLight.make_sun()
	add_child(sun)
	MoonLight.set_sun_dir(Vector3(0.3, -0.5, 0.8).normalized(), sun)
	var we: WorldEnvironment = WorldEnvironment.new()
	we.environment = MoonLight.make_environment()
	add_child(we)
	_cam = Camera3D.new()
	_cam.far = 8000.0
	add_child(_cam)
	_cam.global_position = Vector3(-120.0, -120.0, GROUND + 40.0) if not inside else Vector3(120.0, 40.0, GROUND + 40.0)
	_cam.look_at(Vector3(20.0, 20.0, GROUND + 25.0) if not inside else Vector3(0.0, 20.0, GROUND + 25.0), Vector3.BACK)
	_cam.make_current()
	_pool = VfxPool.new()
	add_child(_pool)
	_pool.setup(128)
	_router = VfxRouter.new(_pool)
	_set = VfxSetB.new()
	add_child(_set)
	_set.setup(_pool, _router)
	_set.set_reduced_motion(reduced, _router)
	_build_scene()


func _build_scene() -> void:
	var hurt: int = _add(1, Vector3(-60.0, 0.0, GROUND + 60.0), 0.2)
	var hover: int = _add(2, Vector3(60.0, 10.0, GROUND + 8.0))
	var pad: int = _add(3, Vector3(0.0, 40.0, GROUND))
	var docked: int = _add(4, Vector3(0.0, 40.0, GROUND + 22.0))
	_view.dk[docked] = 2
	_view.lk[docked] = pad
	_view.sp[docked] = Vector3(0.4, 1.0, 1.0)
	_hauler = _add(5, Vector3(-90.0, 30.0, GROUND + 50.0))
	var wreck: int = _add(EntityId.WRECK_SLOT_MIN + 1, Vector3(-115.0, 30.0, GROUND + 42.0))
	_view.lk[wreck] = _hauler
	var site: int = _add(6, Vector3(80.0, 60.0, GROUND + 8.0), 0.45)
	_view.fl[site] = BuildScaffoldPool.FLAG_BUILDING
	var core: int = _add(7, Vector3(130.0, 40.0, GROUND + 25.0))
	_ships = PackedInt32Array([hurt, hover, docked, _hauler])
	_structs = PackedInt32Array([pad, site, core])
	_wrecks = PackedInt32Array([wreck])
	var _s: bool = _set.domes.show_dome(core, _view.pos(core), 70.0, 1.0)
	var _r: bool = _set.domes.ripple(core, _view.pos(core) + Vector3(-50.0, -10.0, 30.0))
	var _x: bool = _pool.spawn(&"vfx_explosion_ship", Vector3(-20.0, -40.0, GROUND + 70.0))


func _process(_delta: float) -> void:
	_frame += 1
	var yaw: float = sin(float(_frame) * 0.05)
	_view.b[_hauler] = Basis(Vector3.BACK, yaw)
	var cam: Vector3 = _cam.global_position
	var _pe: int = _set.puffs.observe(_view, _ships, cam, DT, _set.smoke_hp01)
	_set.puffs.update(DT)
	var _u: int = _set.domes.update(DT, cam)
	var _sp: int = _set.span_driver.observe(_view, _ships, _wrecks, cam, DT)
	var _sc: int = _set.scaffold.observe(_view, _structs, cam)
	var _d: int = _set.dust.observe(_view, _ships, cam, DT)
	_pool.update(DT)
	if _frame >= frames_target:
		if not shot_path.is_empty():
			var _e: Error = get_viewport().get_texture().get_image().save_png(shot_path)
		get_tree().quit(0)
