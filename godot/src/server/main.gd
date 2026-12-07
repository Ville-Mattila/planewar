class_name ServerMain extends Node
## server/main.gd (04 s7, s9.2; NET-15): the headless match process. FleetAgent starts
## `godot --headless --path <release> res://src/server/main.tscn --role server --pool-slot N [--enet-port P] [--ws-port P]`
## (the flags may also follow `--`). `_ready` parses them (ServerFlags; a bad command line exits 2) and the process waits
## POOLED; `start` hands it an allocated ServerSession plus its listeners and from then on `_physics_process` runs exactly
## one ServerSession.tick() per physics tick (project physics_ticks_per_second = 30, rules.tick_hz). The ENet (NET-12) and
## WebSocket (NET-13) listeners on `flags.enet_port` / `flags.ws_port` and the POOLED -> ALLOCATED allocation from
## FleetManager (NET-22, NET-29) plug in through `start`; until they land the process only validates its flags.

const EXIT_BAD_FLAGS: int = 2

var flags: ServerFlags = null
var session: ServerSession = null


func _ready() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.is_empty():
		args = ServerFlags.from_role(OS.get_cmdline_args())
	flags = ServerFlags.parse(args)
	if not flags.ok():
		Log.error(&"server", "bad command line: %s" % flags.error)
		get_tree().quit(EXIT_BAD_FLAGS)
		return
	Log.info(&"server", "pool slot %d: ENet port %d, WebSocket port %d (listeners: NET-12 / NET-13)"
			% [flags.pool_slot, flags.enet_port, flags.ws_port])
	set_physics_process(false)


## Starts ticking `s` with `listeners` (each added to the session once).
func start(s: ServerSession, listeners: Array[Transport]) -> void:
	session = s
	for t: Transport in listeners:
		session.add_transport(t)
	set_physics_process(true)


func _physics_process(_delta: float) -> void:
	if session != null:
		session.tick()
