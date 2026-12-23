class_name DevMatchServer extends Node
## APP-02 (dev only, excluded with `dev_match*.gd`): a headless match on ENet for the dev connect entry, until the
## match process has its own listeners (NET-22 / NET-29).
## `godot --headless --path godot res://scenes/app/dev_match.tscn -- --serve=7777 [--map=cradle --bots=1]`
## Keys come from `PW_JOIN_KEY_CURRENT`. The human slot 0 gets one Dart flying beside its Core.

const DART_ALT_M: float = 400.0
const DART_OFFSET_RAD: float = 0.02
const BIND: String = "127.0.0.1"

var session: ServerSession = null
var transport: ENetTransport = ENetTransport.new_server()


func start(o: DevMatchOptions, port: int, content: ContentSet) -> Result:
	var keys: JoinKeys = JoinKeys.from_env()
	if not keys.ok():
		return Result.failure(ERR_UNCONFIGURED, keys.error)
	var setup: MatchSetup = o.to_setup()
	var w: SimWorld = MatchWorldBuilder.build_world(setup, content, true)
	if w == null:
		return Result.failure(ERR_CANT_CREATE, MatchWorldBuilder.last_error)
	var d: AiDriver = MatchWorldBuilder.make_driver(setup, content, w)
	if d == null:
		return Result.failure(ERR_CANT_CREATE, MatchWorldBuilder.last_error)
	MatchWorldBuilder.register_kit_units(w, d)
	_spawn_dart(w, content)
	session = ServerSession.new(w, content, d)
	session.map_id = String(setup.map_id)
	session.tokens = JoinTokenVerifier.new(keys, DevMatchToken.match_id(), content.content_hash)
	for s: MatchSlot in setup.slots:
		if s.kind == PlayerTable.KIND_BOT:
			session.add_bot(s.slot, s.difficulty)
		else:
			session.add_human_seat(s.slot, s.team)
	var err: Error = transport.listen(port, ENetTransport.MAX_CLIENTS, BIND)
	if err != OK:
		return Result.failure(err, "cannot listen on port %d" % port)
	session.add_transport(transport)
	return Result.success()


func _spawn_dart(w: SimWorld, content: ContentSet) -> void:
	var core_def: int = content.entity_index[&"core"]
	var core: int = MatchQueries.own_structure(w.view(), DevMatchOptions.LOCAL_SLOT, core_def)
	var dir: Vector3 = w.view().pos(core).normalized() if core != 0 else Vector3.RIGHT
	var fwd: Vector3 = dir.cross(Vector3.UP).normalized()
	var at: Vector3 = (dir + fwd * DART_OFFSET_RAD).normalized() * (Sphere.PLANET_RADIUS + DART_ALT_M)
	var dart: int = content.entity_index[&"dart"]
	var speed: float = content.ships[dart - DefRanges.SHIP_BASE].v_cruise
	var _r: CommandResult = w.apply_command(CommandPayload.debug_spawn(DevMatchOptions.LOCAL_SLOT, dart, 0, 0, at, fwd * speed, fwd))


func _physics_process(_delta: float) -> void:
	if session != null:
		session.tick()


func _exit_tree() -> void:
	transport.shutdown()
