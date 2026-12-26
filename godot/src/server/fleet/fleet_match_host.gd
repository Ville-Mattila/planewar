class_name FleetMatchHost extends RefCounted
## Turns the relayed allocation (04 s9.3; NET-30) into a running match in two steps, because a production map takes
## longer to load than the 3 s ACK allows: `allocate` checks the config and the join keys, opens this pool slot's ENet
## and WebSocket listeners and returns the ACK status; `build`, called once the ACK has left, makes the world, the
## shipped AiDriver for the bots, the ServerSession, its MatchLifecycle and the FleetAgentClient. A pooled process hosts
## one match in its life. ACK status: 200 taken (also a repeat of the same match), 409 already busy, 422 the config is
## refused, 500 this process cannot host it.

var lifecycle: MatchLifecycle = null
var client: FleetAgentClient = null
var listeners: Array[Transport] = []

var _env: FleetEnv
var _config: MatchConfig = null
var _content: ContentSet
var _flags: ServerFlags


func _init(env: FleetEnv, content: ContentSet, flags: ServerFlags) -> void:
	_env = env
	_content = content
	_flags = flags


func allocate(body: Dictionary) -> int:
	var raw: Variant = body.get("config")
	if not raw is Dictionary:
		return 422
	var d: Dictionary = raw
	var config: MatchConfig = MatchConfig.from_dict(d, _content)
	if not config.ok() or config.match_id.is_empty():
		Log.error(&"server", "allocation refused: %s" % ", ".join(config.errors))
		return 422
	if _config != null:
		return 200 if _config.match_id == config.match_id else 409
	var keys: JoinKeys = JoinKeys.from_env()
	if not keys.ok() or not _listen():
		Log.error(&"server", "allocation failed: %s" % (keys.error if not keys.ok() else "a listener did not open"))
		return 500
	_config = config
	return 200


## True while an acknowledged allocation waits for `build`.
func pending() -> bool:
	return _config != null and lifecycle == null


## Builds the acknowledged match; false (logged) when it cannot be, and the process should exit: FleetManager voids the
## match when no heartbeat comes.
func build() -> bool:
	if not pending():
		return lifecycle != null
	var seed_value: int = randi()
	var world: SimWorld = _config.new_world(_content, seed_value)
	if world == null:
		return false
	var driver: AiDriver = AiSession.make(_content, world.terrain(), StartKits.MAPS_ROOT + _config.map_id,
			Rng.new(seed_value), _teams(_config))
	if driver == null:
		Log.error(&"server", "AiSession.make: %s" % AiSession.last_error)
		return false
	var life: MatchLifecycle = MatchLifecycle.new(ServerSession.new(world, _content, driver), _content)
	if not life.allocate(_config):
		return false
	lifecycle = life
	client = FleetAgentClient.new(_env, life, _content, seed_value)
	return true


# ENet on every interface, WebSocket on loopback behind Caddy (04 s12.2); port 0 = that listener is off.
func _listen() -> bool:
	if _flags.enet_port != 0:
		var enet: ENetTransport = ENetTransport.new_server()
		if enet.listen(_flags.enet_port) != OK:
			return false
		listeners.append(enet)
	if _flags.ws_port != 0:
		var ws: WebSocketTransport = WebSocketTransport.new()
		if ws.listen(_flags.ws_port) != OK:
			return false
		listeners.append(ws)
	return true


static func _teams(config: MatchConfig) -> PackedInt32Array:
	var teams: PackedInt32Array = PackedInt32Array()
	for slot: int in config.slots:
		var t: int = config.team_of(slot)
		if not teams.has(t):
			var _a: bool = teams.push_back(t)
	teams.sort()
	return teams
