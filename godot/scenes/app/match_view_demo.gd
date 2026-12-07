class_name MatchViewDemo extends Node3D
## UX-65 demo / perf harness: cradle with two start kits, a Dart possessed and firing, MatchView drawing it, a chase camera.
## Args after `--`: `--frames=N` (print frame p50 / p95 and quit), `--shot=<png>`, `--map=<id>`, `--slots=<n>` (default 2).

const SCENE: String = "res://scenes/app/match.tscn"
const WARMUP_FRAMES: int = 30
const CHASE_BACK_M: float = 45.0
const CHASE_UP_M: float = 14.0
const SPAWN_ALT_M: float = 400.0

var frames_target: int = 0
var shot_path: String = ""
var map_id: String = "cradle"

var _mc: MatchController = null
var _mv: MatchView = null
var _cam: Camera3D = null
var _content: ContentSet = null
var _frame: int = 0
var _ft: PackedFloat32Array = PackedFloat32Array()
var _hero: int = 0


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--frames="):
			frames_target = int(arg.substr(9))
		elif arg.begins_with("--shot="):
			shot_path = arg.substr(7)
		elif arg.begins_with("--map="):
			map_id = arg.substr(6)
	_mc = MatchController.new()
	_cam = Camera3D.new()
	_content = _load_content()
	add_child(_mc)
	var s: MatchSetup = MatchSetup.new()
	s.map_id = StringName(map_id)
	s.seed_value = 7
	var _a: MatchSetup = s.add(MatchSlot.make(0, 0, &"vanguard", PlayerTable.KIND_HUMAN))
	var _b: MatchSetup = s.add(MatchSlot.make(1 if map_id == "tiny_test" else 2, 1, &"vanguard", PlayerTable.KIND_BOT, &"easy"))
	var res: Result = _mc.start(s, _content, true)
	if not res.ok:
		push_error("match_view_demo: %s" % res.message)
		get_tree().quit(1)
		return
	_cam.far = CamMath.FAR_PLANE
	add_child(_cam)
	_cam.make_current()
	_mv = (load(SCENE) as PackedScene).instantiate() as MatchView
	add_child(_mv)
	var _e: Error = _mv.bind(_mc, _content, _cam)
	_hero = _spawn_dart()
	var _p: CommandResult = _mc.possess(_hero)
	_mc.router.sampler = _fire
	_mc.apply_settings({"tier": InputClass.TIER_RAW})


static func _load_content() -> ContentSet:
	var texts: Dictionary = {}
	for f: String in DirAccess.get_files_at("res://content/defs/"):
		if f.ends_with(".json"):
			texts[f] = FileAccess.get_file_as_string("res://content/defs/" + f)
	return ContentLoader.build(texts, {})


func _fire() -> PilotInput:
	var p: PilotInput = PilotInput.new()
	p.buttons = PilotInput.FIRE1
	return p


func _spawn_dart() -> int:
	var v: SimView = _mc.view()
	var dir: Vector3 = v.pos(v.structures()[0]).normalized()
	var def: int = _content.entity_index[&"dart"]
	var sd: ShipDef = _content.ships[def - DefRanges.SHIP_BASE]
	var fwd: Vector3 = dir.cross(Vector3.UP).normalized()
	var cmd: Command = CommandPayload.debug_spawn(0, def, 0, 0, dir * (Sphere.PLANET_RADIUS + SPAWN_ALT_M), fwd * sd.v_cruise, fwd)
	var _r: CommandResult = _mc.world().apply_command(cmd)
	_mc.tick_once()
	for e: SimEvent in _mc.events():
		if e.kind == SimEvent.Kind.SPAWN and v.team(e.a) == 0 and DefRanges.kind_of(v.def_id(e.a)) == DefRanges.K_SHIP:
			return e.a
	return 0


func _process(delta: float) -> void:
	if _mv == null:
		return
	if _mc.render.has_pose:
		var xf: Transform3D = _mc.render_pose(_mc.alpha())
		var up: Vector3 = xf.origin.normalized()
		var fwd: Vector3 = -xf.basis.z
		fwd = (fwd - up * fwd.dot(up)).normalized()
		_cam.global_position = xf.origin - fwd * CHASE_BACK_M + up * CHASE_UP_M
		_cam.global_basis = Basis.looking_at((xf.origin - _cam.global_position).normalized(), up)
	_frame += 1
	if _frame > WARMUP_FRAMES:
		var _a: bool = _ft.push_back(delta * 1000.0)
	if frames_target > 0 and _frame >= frames_target:
		_finish()


func _finish() -> void:
	_ft.sort()
	var n: int = _ft.size()
	if n > 0:
		print("MATCH_VIEW_DEMO map=%s frames=%d frame_ms_p50=%.2f p95=%.2f views=%d far=%d projectiles=%d vfx_spawned=%d sfx_handled=%d chunks=%d" % [
			map_id, n, _ft[n >> 1], _ft[int(float(n - 1) * 0.95)], _mv.entity_pool.last_views, _mv.entity_pool.last_far,
			_mv.projectiles.instance_total(), _mv.vfx_pool.spawned_total, _mv.sfx_router.handled, _mv.renderer.visible_chunks()])
	if not shot_path.is_empty():
		var _e: Error = get_viewport().get_texture().get_image().save_png(shot_path)
	get_tree().quit(0)
