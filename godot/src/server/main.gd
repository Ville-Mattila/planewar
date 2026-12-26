class_name ServerMain extends Node
## server/main.gd (04 s7, s9.2; NET-15): the headless match process. FleetAgent starts
## `godot --headless --path <release> res://src/server/main.tscn --role server --pool-slot N [--enet-port P] [--ws-port P]`
## (the flags may also follow `--`). `_ready` parses them (ServerFlags; a bad command line exits 2) and the process waits
## POOLED; `start_match` hands it an allocated MatchLifecycle plus its listeners and from then on `_physics_process` runs
## exactly one MatchLifecycle.tick() (which ticks the session) per physics tick (project physics_ticks_per_second = 30,
## rules.tick_hz). `start` is the bare-session form. The ENet (NET-12) and WebSocket (NET-13) listeners on
## `flags.enet_port` / `flags.ws_port` and the allocation intake from FleetManager (NET-30, `fleet/MODULE.md`) plug in
## through `start_match`; without the FleetManager environment the process only validates its flags and waits. The
## process exits 0 once the FleetAgentClient is finished.

const EXIT_BAD_FLAGS: int = 2
const EXIT_NO_KEYS: int = 3
const _EXIT_NO_MATCH: int = 1              ## an acknowledged allocation could not be built

var flags: ServerFlags = null
var session: ServerSession = null
var lifecycle: MatchLifecycle = null
var telemetry: ServerTelemetry = null         ## JSON log, metrics push, match summary (NET-35, metrics/MODULE.md)

var _intake: AllocListener = null
var _host: FleetMatchHost = null
var _exit: Callable = _quit_clean          ## a test replaces it


func _ready() -> void:
	telemetry = ServerTelemetry.from_env()
	telemetry.open()
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.is_empty():
		args = ServerFlags.from_role(OS.get_cmdline_args())
	flags = ServerFlags.parse(args)
	if not flags.ok():
		Log.error(&"server", "bad command line: %s" % flags.error)
		get_tree().quit(EXIT_BAD_FLAGS)
		return
	Log.info(&"server", "pool slot %d: ENet port %d, WebSocket port %d" % [flags.pool_slot, flags.enet_port, flags.ws_port])
	set_physics_process(false)
	_open_intake()


# A pooled process with a FleetManager loads the content now (04 s8 pre-warm) and waits for its allocation.
func _open_intake() -> void:
	var env: FleetEnv = FleetEnv.from_env()
	if not env.error.is_empty():
		Log.error(&"server", "bad environment: %s" % env.error)
		get_tree().quit(EXIT_NO_KEYS)
		return
	if not env.enabled():
		return
	if ContentDB.content_set() == null:
		var loaded: Result = ContentDB.load_all()
		if not loaded.ok:
			Log.error(&"server", "content failed to load: %s" % loaded.message)
			get_tree().quit(EXIT_BAD_FLAGS)
			return
	_host = FleetMatchHost.new(env, ContentDB.content_set(), flags)
	_intake = AllocListener.new()
	_intake.handler = _host.allocate
	_intake.token = env.token
	var port: int = env.control_port if env.control_port > 0 else AllocListener.PORT_BASE + flags.pool_slot
	if _intake.listen(port) != OK:
		Log.error(&"server", "the allocation port of slot %d is taken" % flags.pool_slot)
		get_tree().quit(EXIT_BAD_FLAGS)
		return
	set_physics_process(true)


## Why the match process must not run `s` ("" = it may): every HELLO of a dedicated server needs a JoinToken (NET-27).
## The text names the environment variable at fault, never a value.
static func refusal(s: ServerSession) -> String:
	if s.tokens == null:
		return "the session has no JoinToken verifier"
	if not s.tokens.keys.ok():
		return s.tokens.keys.error
	return ""


## Starts ticking `s` with `listeners` (each added to the session once). A session with a `refusal` is never ticked and
## gets no listener; the process exits EXIT_NO_KEYS.
func start(s: ServerSession, listeners: Array[Transport]) -> void:
	var why: String = refusal(s)
	if not why.is_empty():
		Log.error(&"server", "refusing to start: %s" % why)
		set_physics_process(false)
		if is_inside_tree():
			get_tree().quit(EXIT_NO_KEYS)
		return
	session = s
	for t: Transport in listeners:
		session.add_transport(t)
	set_physics_process(true)


## `start` for an allocated match: the same refusal and listeners, then the lifecycle is what ticks.
func start_match(m: MatchLifecycle, listeners: Array[Transport]) -> void:
	start(m.session, listeners)
	if session == m.session:
		lifecycle = m


func _physics_process(_delta: float) -> void:
	if _intake != null:
		_intake.poll()                          # sends the ACK
		if lifecycle == null and _host.pending():
			if _host.build():
				start_match(_host.lifecycle, _host.listeners)
			else:
				get_tree().quit(_EXIT_NO_MATCH)
	if lifecycle != null:
		lifecycle.tick()
	elif session != null:
		session.tick()
	if _host != null and lifecycle != null:
		_host.client.poll()
	if session != null and telemetry != null:
		if _host != null and lifecycle != null:
			telemetry.replay_object = _host.client.replay.object_key    # opened at match start, "" = none
		telemetry.poll(session, lifecycle, Time.get_ticks_msec())
	if _host != null and lifecycle != null and _host.client.finished():
		_exit.call()


func _quit_clean() -> void:
	get_tree().quit(0)
