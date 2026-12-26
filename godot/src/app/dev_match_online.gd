class_name DevMatchOnline extends DevMatch
## APP-02 (dev only, excluded from every export preset with `dev_match*.gd`): the dev connect entry.
## `godot --path godot res://scenes/app/dev_match.tscn -- --connect=127.0.0.1:7777 [--slot=0 --team=0 --possess=dart
## --seconds=8 --shot=<png>]`, or `--connect=ws://host:port`. The join token is signed here from `PW_JOIN_KEY_CURRENT`
## (`DevMatchToken`), sent once and never logged. Once PLAYING it builds the same view and HUD as `DevMatch`; an end of
## the match goes to the screen flow (`OnlineScreens`).

const BUILD_WAIT_FRAMES: int = 90   ## frames to wait for the own Core before building the view anyway

var online: OnlineMatchController = null
var flow: ScreenFlow = null
var built: bool = false

var _waited: int = 0
var _address: String = ""


func _ready() -> void:
	if not auto_start:
		return
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var res: Result = connect_dev(DevMatchOptions.parse(args), args, JoinKeys.from_env())
	if not res.ok:
		push_error("dev_match: %s" % res.message)
		get_tree().quit(1)


## `--connect`, `--slot`, `--team` of `args`; `keys` sign the token.
func connect_dev(o: DevMatchOptions, args: PackedStringArray, keys: JoinKeys, content: ContentSet = null) -> Result:
	opts = o
	_content = content if content != null else _load_content()
	if _content == null:
		return Result.failure(ERR_UNCONFIGURED, "no content set")
	var slot: int = int(arg_of(args, "slot", "0"))
	var token: PackedByteArray = DevMatchToken.sign(keys, slot, int(arg_of(args, "team", "0")), _content.content_hash,
			floori(Time.get_unix_time_from_system()))
	if token.is_empty():
		return Result.failure(ERR_UNCONFIGURED, keys.error if not keys.ok() else "bad --slot or --team")
	_address = arg_of(args, "connect", "")
	var transport: Transport = open_transport(_address)
	if transport == null:
		return Result.failure(ERR_CANT_CONNECT, "cannot connect to '%s' (host:port or ws://...)" % _address)
	return join_match(transport, slot, token)


## The controller joins over `transport`; the screen flow starts on an empty MATCH screen.
func join_match(transport: Transport, slot: int, token: PackedByteArray) -> Result:
	_make_host()
	var address: String = _address
	var connectors: Array[Callable] = []
	if not address.is_empty():
		connectors.append(func() -> Transport: return open_transport(address))
	var res: Result = host.open(MatchRequest.online(transport, slot, token, connectors), _content)
	online = host.controller as OnlineMatchController
	controller = online
	var _a: int = online.match_ended.connect(_on_ended)
	var _b: int = online.match_resumed.connect(func() -> void: var _r: bool = OnlineScreens.resume(flow))
	if res.ok:
		_pending_possess = opts.possess
		_build_flow()
	return res


static func arg_of(args: PackedStringArray, name: String, fallback: String) -> String:
	for a: String in args:
		if a.begins_with("--%s=" % name):
			return a.get_slice("=", 1)
	return fallback


## ENet for `host:port`, WebSocket for a `ws(s)://` URL; null when the address is not one or cannot start.
static func open_transport(address: String) -> Transport:
	if address.begins_with("ws://") or address.begins_with("wss://"):
		var ws: WebSocketTransport = WebSocketTransport.new()
		return ws if ws.connect_to_url(address) == OK else null
	var at: int = address.rfind(":")
	if at <= 0 or not address.substr(at + 1).is_valid_int():
		return null
	var enet: ENetTransport = ENetTransport.new_client()
	return enet if enet.connect_to(address.substr(0, at), int(address.substr(at + 1))) == OK else null


func _build_flow() -> void:
	var layer: CanvasLayer = CanvasLayer.new()
	add_child(layer)
	var host: Control = Control.new()
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(host)
	flow = ScreenFlow.new()
	add_child(flow)
	flow.setup(host)
	flow.register(ScreenId.MATCH, func() -> FlowScreen:
		var blank: FlowScreen = FlowScreen.new()
		blank.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return blank)
	for id: StringName in [ScreenId.RECONNECTING, ScreenId.RESULTS, ScreenId.MAIN_MENU]:
		var scene: PackedScene = load(ScreenRoutes.SCENE_DIR + String(id) + ".tscn") as PackedScene
		flow.register(id, func() -> FlowScreen: return ScreenHost.make(scene))
	var _s: bool = flow.start(ScreenId.MATCH)


func _process(delta: float) -> void:
	if built:
		super(delta)
		return
	if online == null or not online.is_running():
		return
	_waited += 1
	var core_def: int = _content.entity_index[&"core"]
	var core: int = MatchQueries.own_structure(online.view(), online.local_slot(), core_def)
	if core != 0 or _waited >= BUILD_WAIT_FRAMES:
		built = true
		_build_view()


## `--possess` waits for the view's warm-up frames: the first draws stall the client long enough for a LINK_WEAK.
func _try_pending_possess() -> void:
	if _frame > WARMUP_FRAMES:
		super()


func on_key(code: Key) -> void:
	if built:
		super(code)


## The capture reads the server's AI state, which a client does not have.
func ai_capture(_id: int) -> String:
	return ""


func _on_ended(outcome: StringName, reason: int) -> void:
	Log.info(&"dev_match", "online match ended: %s (%d)" % [outcome, reason])
	var team: int = online.client.team
	var _r: bool = OnlineScreens.route(flow, outcome, reason, online.client.local_player, team, online.winner_team())
