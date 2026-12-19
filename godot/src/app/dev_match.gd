class_name DevMatch extends Node
## UX-66: the dev offline match entry (`scenes/app/dev_match.tscn`, never exported). Starts a `MatchController` match from
## `DevMatchOptions` without the menu flow (boot.tscn and ScreenFlow untouched), mounts `MatchView` with the UX-60
## `ChaseCameraDriver` as its camera hook, the ChaseHud (UX-54) and `FlightInstruments` under one HudRoot, and queues the
## PRODUCE list of `content/ui/dev_match.json`. Dev keys: O possess the entity under the cursor, F1 nearest own Dart,
## F2 nearest own Siege Crawler, F3 release, F4 Quick Fly (UX-23), F5 Roster (UX-70), F9 ai_capture of the entity under the cursor, F10 HUD on / off (clean footage).

const MOUNT_SCENE: String = "res://scenes/app/match.tscn"
const CAPTURE_DIR: String = "user://captures"
const WARMUP_FRAMES: int = 30
const KEY_POSSESS: Key = KEY_O   ## P is the ROSTER intent (UX-70)
const KEY_DART: Key = KEY_F1
const KEY_CRAWLER: Key = KEY_F2
const KEY_RELEASE: Key = KEY_F3
const KEY_QUICK_FLY: Key = KEY_F4
const KEY_ROSTER: Key = KEY_F5   ## UX-70: the ROSTER intent until the input lane maps P (needs input)
const KEY_CAPTURE: Key = KEY_F9
const KEY_HUD: Key = KEY_F10

var opts: DevMatchOptions = DevMatchOptions.new()
var controller: MatchController = null
var match_view: MatchView = null
var camera: Camera3D = null
var orbit: CameraIntentDriver = null
var rig: CameraRig = null
var chase: ChaseCameraDriver = null     ## the rig's Chase tier driver
var overlay: CameraOverlay = null
var quality: QualityManager = null       ## TA-31: bound to the match view; the boot benchmark is APP-01's
var ui_host: MatchUiHost = null          ## UX-69: alert feed, ghosts, re-embodiment chooser, Quick Fly
var hud_root: HudRoot = null
var flight_hud: DevFlightHud = null
var production: DevMatchProduction = DevMatchProduction.new()
var auto_start: bool = true       ## false: a test calls `start` itself
var last_capture_path: String = ""

var _content: ContentSet = null
var _pending_possess: StringName = &""
var _frame: int = 0
var _elapsed: float = 0.0
var _ft: PackedFloat32Array = PackedFloat32Array()


func _ready() -> void:
	if not auto_start:
		return
	var res: Result = start(DevMatchOptions.parse(OS.get_cmdline_user_args()))
	if not res.ok:
		push_error("dev_match: %s" % res.message)
		get_tree().quit(1)


## Builds the match and every part around it; the Result carries the reason on failure.
func start(o: DevMatchOptions, content: ContentSet = null) -> Result:
	opts = o
	_content = content if content != null else _load_content()
	if _content == null:
		return Result.failure(ERR_UNCONFIGURED, "no content set")
	controller = MatchController.new()
	add_child(controller)
	var res: Result = controller.start(o.to_setup(), _content, true)
	if not res.ok:
		return res
	var _n: int = production.queue_all(controller, _content)
	for r: String in production.rejected:
		Log.info(&"dev_match", "PRODUCE not queued: %s" % r)
	for _i: int in o.warp_ticks:
		controller.tick_once()
	_build_view()
	_build_hud()
	_pending_possess = o.possess
	if o.stage:
		_stage_demo()
	return Result.success()


## `--stage=1` (screenshots): a damaged Dart beside the Core (smoke), an ALERT event (feed row) and a fog ghost.
func _stage_demo() -> void:
	var core: Vector3 = _core_dir()
	var d: int = _content.entity_index[&"dart"]
	var fwd: Vector3 = _tangent(core)
	var at: Vector3 = (core + fwd * 0.012).normalized() * (Sphere.PLANET_RADIUS + 160.0)
	var _r: CommandResult = controller.world().apply_command(CommandPayload.debug_spawn(0, d, 0, 0, at, Vector3.ZERO, fwd))
	controller.tick_once()
	for id: int in controller.view().ships():
		if controller.view().team(id) == 0:
			var _h: CommandResult = controller.world().apply_command(CommandPayload.debug_set(0, id, CommandPayload.SET_HP, 20.0))
	var ev: SimEvent = SimEvent.new()
	ev.kind = SimEvent.Kind.ALERT
	ev.a = AlertKind.Kind.BASE_UNDER_ATTACK
	ev.pos = core * Sphere.PLANET_RADIUS
	controller.session().last_events = [ev]
	controller.ticked.emit(controller.tick())
	ui_host.watcher.tracker.on_removed(EntityId.make(900, 1), Protocol.RosterRemoveReason.OUT_OF_VISION, d, 1, (core - fwd * 0.02).normalized() * (Sphere.PLANET_RADIUS + 30.0), ui_host.now_s)


func _load_content() -> ContentSet:
	if ContentDB.content_set() == null:
		var r: Result = ContentDB.load_all()
		if not r.ok:
			return null
	return ContentDB.content_set()


func _build_view() -> void:
	var world: Node3D = (load(MOUNT_SCENE) as PackedScene).instantiate() as Node3D   # plain mount (UX-65)
	add_child(world)
	camera = Camera3D.new()
	camera.far = CamMath.FAR_PLANE
	world.add_child(camera)
	camera.make_current()
	quality = QualityManager.new()
	add_child(quality)
	var _q: Error = quality.setup(_content.quality_tiers, QualityProbe.detect(), get_viewport(), _content.quality_benchmark)
	match_view = MatchView.new()
	match_view.quality = quality
	match_view.reduced_motion = opts.reduced
	world.add_child(match_view)
	var core_dir: Vector3 = _core_dir()
	orbit = CameraIntentDriver.new()
	orbit.camera = camera
	orbit.core_dir = core_dir
	add_child(orbit)
	orbit.bind(controller.router)
	var at: Vector3 = core_dir.rotated(Vector3.UP, deg_to_rad(opts.focus_deg))
	orbit.controller.set_focus(at, _tangent(at), opts.altitude_m)
	rig = CameraRig.new()
	add_child(rig)
	rig.bind(controller, orbit, camera, _content)   # owns the Chase driver and the UX-14 player; stepped by MatchView's camera_hook (03 s10.2 order)
	chase = rig.driver
	rig.reduced_motion = opts.reduced
	match_view.camera_hook = rig.step
	var _e: Error = match_view.bind(controller, _content, camera)


func _build_hud() -> void:
	var layer: CanvasLayer = CanvasLayer.new()
	add_child(layer)
	hud_root = (load("res://scenes/ui/hud_root.tscn") as PackedScene).instantiate() as HudRoot
	layer.add_child(hud_root)
	hud_root.refresh(get_window())
	if not get_window().size_changed.is_connected(_on_window_resized):
		var _a: int = get_window().size_changed.connect(_on_window_resized)
	var _h: ChaseHudHost = controller.attach_hud(hud_root)
	flight_hud = DevFlightHud.new()
	add_child(flight_hud)
	flight_hud.home_dir = _core_dir()
	flight_hud.attach(hud_root, controller)
	overlay = CameraOverlay.new()
	layer.add_child(overlay)
	overlay.bind(rig)
	ui_host = MatchUiHost.new()
	add_child(ui_host)
	ui_host.quality = quality
	ui_host.bind(controller, rig, hud_root, match_view, _content)
	ui_host.apply_prefs({"pip_2d": opts.pip_2d})
	hud_root.visible = opts.hud


func _on_window_resized() -> void:
	hud_root.refresh(get_window())


func _core_dir() -> Vector3:
	var core_def: int = _content.entity_index[&"core"]
	var core: int = DevMatchPick.own_structure(controller.view(), controller.local_slot(), core_def)
	return controller.view().pos(core).normalized() if core != 0 else Vector3.RIGHT


static func _tangent(dir: Vector3) -> Vector3:
	var t: Vector3 = dir.cross(Vector3.UP)
	if t.length_squared() < OrbitController.MIN_LEN2:
		t = dir.cross(Vector3.BACK)
	return t.normalized()


func _process(delta: float) -> void:
	if controller == null:
		return
	_try_pending_possess()
	_frame += 1
	_elapsed += delta
	if _frame > WARMUP_FRAMES:
		var _p: bool = _ft.push_back(delta * 1000.0)
	if (opts.frames > 0 and _frame >= opts.frames) or (opts.seconds > 0.0 and _elapsed >= opts.seconds):
		_finish()


## `--possess=dart|crawler`: possess the first own one as soon as production delivers it.
func _try_pending_possess() -> void:
	if _pending_possess == &"" or controller.possessed_id != 0:
		return
	var id: int = nearest_own_of(&"dart" if _pending_possess == &"dart" else &"siege_crawler")
	if id != 0 and controller.possess(id).code == CommandResult.Code.ACCEPTED:
		_pending_possess = &""


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo:
		on_key((event as InputEventKey).keycode)


## The dev keys; public so a scene test injects them.
func on_key(code: Key) -> void:
	if controller == null:
		return
	match code:
		KEY_POSSESS:
			var id: int = entity_under_cursor()
			if id != 0:
				controller.router.intent.emit(Intents.POSSESS, {Intents.K_ENTITY: id})
		KEY_DART:
			var _d: int = possess_nearest(&"dart")
		KEY_CRAWLER:
			var _c: int = possess_nearest(&"siege_crawler")
		KEY_RELEASE:
			controller.router.intent.emit(Intents.RELEASE, {})
		KEY_QUICK_FLY:
			controller.router.intent.emit(Intents.QUICK_FLY, {})
		KEY_ROSTER:
			controller.router.intent.emit(Intents.ROSTER, {})
		KEY_CAPTURE:
			var _w: String = ai_capture(entity_under_cursor())
		KEY_HUD:
			hud_root.visible = not hud_root.visible


func possess_nearest(def: StringName) -> int:
	var id: int = nearest_own_of(def)
	if id != 0:
		controller.router.intent.emit(Intents.POSSESS, {Intents.K_ENTITY: id})
	return id


func nearest_own_of(def: StringName) -> int:
	var def_id: int = _content.entity_index[def]
	return DevMatchPick.nearest_own(controller.view(), controller.local_slot(), def_id, camera.global_position)


func entity_under_cursor() -> int:
	var mouse: Vector2 = get_viewport().get_mouse_position()
	return DevMatchPick.under_ray(controller.view(), camera.project_ray_origin(mouse), camera.project_ray_normal(mouse))


## 05 s11.1 `ai_capture <entity>`: SituationCapture of `id` written to `user://captures/<tick>_<id>.json`; "" when `id` is not alive.
func ai_capture(id: int) -> String:
	var s: Dictionary = SituationCapture.capture(controller.view(), controller.session().ai().state, id)
	if s.is_empty():
		return ""
	var _d: Error = DirAccess.make_dir_recursive_absolute(CAPTURE_DIR)
	last_capture_path = "%s/%d_%d.json" % [CAPTURE_DIR, controller.tick(), id]
	var f: FileAccess = FileAccess.open(last_capture_path, FileAccess.WRITE)
	if f == null:
		return ""
	var _ok: bool = f.store_string(SituationCapture.to_json(s))
	return last_capture_path


func _finish() -> void:
	_ft.sort()
	var n: int = _ft.size()
	if n > 0:
		print("DEV_MATCH frames=%d frame_ms_p50=%.2f p95=%.2f tick=%d possessed=%d" % [
			n, _ft[n >> 1], _ft[int(float(n - 1) * 0.95)], controller.tick(), controller.possessed_id])
	if ui_host != null and ui_host.pip != null:
		var pv: PipView = ui_host.pip
		print("DEV_MATCH pip mode=%d why=%d renders=%d draw_calls_last=%d peak=%d budget=%d" % [
			pv.policy.mode(), pv.policy.why(), pv.renders, pv.last_draw_calls, pv.peak_draw_calls, pv.policy.budget()])
	if not opts.shot_path.is_empty():
		var _e: Error = get_viewport().get_texture().get_image().save_png(opts.shot_path)
	get_tree().quit(0)
