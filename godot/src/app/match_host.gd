class_name MatchHost extends Node
## APP-04: everything one running match owns: the `MatchController` of a `MatchRequest`, `MatchView` under the plain
## mount scene, camera rig, HUD, flight instruments, alerts / roster / PiP host. `MatchFlow` (the shipped screens) and
## `DevMatch` both build their match through it. `open` first, then `build_view` once the controller is running (an
## online one runs from its first PLAYING tick). Freeing the node ends the match.

const MOUNT_SCENE: String = "res://scenes/app/match.tscn"
const HUD_SCENE: String = "res://scenes/ui/hud_root.tscn"

var controller: MatchController = null
var content: ContentSet = null
var match_view: MatchView = null
var camera: Camera3D = null
var orbit: CameraIntentDriver = null
var rig: CameraRig = null
var overlay: CameraOverlay = null
var quality: QualityManager = null       ## set before `build_view` to share boot's; else one is made
var ui_host: MatchUiHost = null
var spectator: SpectatorHost = null     ## UX-42: takes over once there is only watching left
var command: MatchCommandHost = null     ## APP-05: selection, orders, building, possession
var hud_root: HudRoot = null
var flight_hud: DevFlightHud = null
var mission_ui: MissionUi = null          ## APP-03: set by `build_view` for a mission
var reduced_motion: bool = false
var altitude_m: float = OrbitController.HOME_ALTITUDE
var focus_deg: float = 0.0               ## the orbit camera starts this many degrees of longitude from the Core
var pip_2d: bool = false
var hud_visible: bool = true

var _layer: CanvasLayer = null


## Starts, loads or joins the match of `request`; on failure the Result carries the reason.
func open(request: MatchRequest, p_content: ContentSet) -> Result:
	if controller != null or p_content == null:
		return Result.failure(ERR_UNCONFIGURED, "a MatchHost opens once, with content")
	content = p_content
	controller = request.make_controller()
	add_child(controller)
	return request.open(controller, content)


## UX-42: an offline match keeps its autosave slot; the toast says when.
func add_autosave(interval_s: float) -> void:
	var saver: Autosave = Autosave.make(controller, interval_s, content.rules.tick_hz)
	ScreenKit.on(saver.written, func(err: Error) -> void:
		if overlay != null:
			overlay.show_reason(tr(&"ui.save.autosaved" if err == OK else &"ui.save.autosave_failed")))
	add_child(saver)


func is_built() -> bool:
	return match_view != null


## Camera, `MatchView` and HUD around the running controller; once.
func build_view() -> Error:
	if controller == null or not controller.is_running() or is_built():
		return ERR_UNCONFIGURED
	var world: Node3D = (load(MOUNT_SCENE) as PackedScene).instantiate() as Node3D   # plain mount (UX-65)
	add_child(world)
	camera = Camera3D.new()
	camera.far = CamMath.FAR_PLANE
	world.add_child(camera)
	camera.make_current()
	if quality == null:
		quality = QualityManager.new()
		add_child(quality)
		var _q: Error = quality.setup(content.quality_tiers, QualityProbe.detect(), get_viewport(), content.quality_benchmark)
	match_view = MatchView.new()
	match_view.quality = quality
	match_view.reduced_motion = reduced_motion
	world.add_child(match_view)
	var home: Vector3 = core_dir()
	orbit = CameraIntentDriver.new()
	orbit.camera = camera
	orbit.core_dir = home
	add_child(orbit)
	orbit.bind(controller.router)
	var at: Vector3 = home.rotated(Vector3.UP, deg_to_rad(focus_deg))
	orbit.controller.set_focus(at, tangent(at), altitude_m)
	rig = CameraRig.new()
	add_child(rig)
	rig.bind(controller, orbit, camera, content)   # owns the Chase driver and the UX-14 player; stepped by MatchView's camera_hook (03 s10.2 order)
	rig.reduced_motion = reduced_motion
	match_view.camera_hook = rig.step
	var err: Error = match_view.bind(controller, content, camera)
	_build_hud(world)
	command = MatchCommandHost.new()   # APP-05: after the HUD, so it lies on top of what the HUD built
	add_child(command)
	command.bind(self)
	spectator = SpectatorHost.new(self)
	add_child(spectator)
	if controller is OnlineMatchController:
		add_child(InterestFeed.new(self))
	return err


func _build_hud(world: Node3D) -> void:
	_layer = CanvasLayer.new()
	add_child(_layer)
	hud_root = (load(HUD_SCENE) as PackedScene).instantiate() as HudRoot
	_layer.add_child(hud_root)
	hud_root.refresh(get_window())
	if not get_window().size_changed.is_connected(_on_window_resized):
		var _a: int = get_window().size_changed.connect(_on_window_resized)
	var _h: ChaseHudHost = controller.attach_hud(hud_root)
	flight_hud = DevFlightHud.new()
	add_child(flight_hud)
	flight_hud.home_dir = core_dir()
	flight_hud.attach(hud_root, controller)
	overlay = CameraOverlay.new()
	_layer.add_child(overlay)
	overlay.bind(rig)
	ui_host = MatchUiHost.new()
	add_child(ui_host)
	ui_host.quality = quality
	ui_host.bind(controller, rig, hud_root, world, content)
	ui_host.apply_prefs({"pip_2d": pip_2d})
	if controller is MissionMatchController:
		mission_ui = MissionUi.new()
		add_child(mission_ui)
		mission_ui.bind(controller as MissionMatchController, rig, hud_root, ui_host)
	hud_root.visible = hud_visible


## A full-canvas Control of the HUD (viewport coordinates), hidden with the HUD under the loading screen.
func add_hud_layer(c: Control, below_hud: bool = false) -> void:
	_layer.add_child(c)
	if below_hud:
		_layer.move_child(c, 0)


## The HUD shows while the match screen (or one over it) is up, and is hidden under the loading screen.
func set_hud_shown(on: bool) -> void:
	if _layer != null:
		_layer.visible = on


## The warm-up is over when the planet has no chunk left to build (LOADING waits for it, so no stall reaches the match).
func planet_settled() -> bool:
	return match_view != null and match_view.renderer != null and match_view.renderer.scheduler.queue.is_empty()


func _on_window_resized() -> void:
	hud_root.refresh(get_window())


func _exit_tree() -> void:
	if hud_root != null and get_window().size_changed.is_connected(_on_window_resized):
		get_window().size_changed.disconnect(_on_window_resized)


## Direction of the own Core; +X before one is known.
func core_dir() -> Vector3:
	var core_def: int = content.entity_index[&"core"]
	var core: int = MatchQueries.own_structure(controller.view(), controller.local_slot(), core_def)
	return controller.view().pos(core).normalized() if core != 0 else Vector3.RIGHT


static func tangent(dir: Vector3) -> Vector3:
	var t: Vector3 = dir.cross(Vector3.UP)
	if t.length_squared() < OrbitController.MIN_LEN2:
		t = dir.cross(Vector3.BACK)
	return t.normalized()
