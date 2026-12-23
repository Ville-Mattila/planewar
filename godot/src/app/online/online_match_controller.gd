class_name OnlineMatchController extends MatchController
## APP-02: the online source of `MatchController` (03 s10.2 frame loop, 04 s5). The same calls over a `ClientSession`:
## `advance` drives `ClientSession.tick` at `rules.tick_hz` from `_process` (so `alpha` is the true fraction between
## ticks), `view()` is the `NetSimView`, the possessed ship renders from `Prediction.render_state`, pilot input goes to
## `set_pilot_input`, commands to `send_command`, and decoded events become the `SimEvent`s of `events()`.
## `is_running` turns true at the first PLAYING tick (`online_ready`); `match_ended(outcome, reason)` fires once, for
## `LOST` (a `Transport.DisconnectReason`), `REFUSED` (`Protocol.RefuseReason`), `MATCH_END` (`Protocol.MatchEndReason`)
## or `BAD_MAP` (the server's map is missing here or differs). World, save, load and pause are refused.

signal online_ready
signal match_ended(outcome: StringName, reason: int)

const LOST: StringName = &"lost"
const REFUSED: StringName = &"refused"
const MATCH_END: StringName = &"match_end"
const BAD_MAP: StringName = &"bad_map"
const FALLBACK_DOCTRINE: StringName = &"vanguard"

var client: ClientSession = null
var outcome: StringName = &""          ## set when the match ended
var reason: int = -1

var _transport: Transport = null
var _ground: Terrain = Terrain.new()   ## loaded in place when WELCOME names the map (the session keeps this reference)
var _ready_to_play: bool = false
var _events: Array[SimEvent] = []
var _asked: int = 0                    ## entity of an unanswered POSSESS
var _dead: Dictionary[int, bool] = {}  ## ids a DEATH / STRUCTURE_LOST event named
var _lost_reason: int = -1


func _init() -> void:
	super()
	set_physics_process(false)


## Joins the match behind `transport` (connecting, or a LocalTransport endpoint) as player `player` with `join_token`.
## Call once, before the first `advance`; the token is only sent, never kept or logged.
func join(content: ContentSet, transport: Transport, player: int, join_token: PackedByteArray) -> Result:
	if client != null or content == null or transport == null:
		return Result.failure(ERR_UNCONFIGURED, "join needs content and a transport, once")
	_content = content
	_transport = transport
	_period = 1.0 / float(content.rules.tick_hz)
	client = ClientSession.new(transport, player)
	client.configure(content, _ground)
	var input_class: int = Protocol.WireInputClass.TOUCH if DisplayServer.is_touchscreen_available() else Protocol.WireInputClass.POINTER
	if not client.hello(content.content_hash, join_token, _platform(), input_class, Protocol.Role.PLAYER):
		return Result.failure(ERR_INVALID_PARAMETER, "HELLO refused: content hash or token size")
	var _a: int = transport.disconnected.connect(_on_lost)
	assists = AssistContextFiller.new(content)
	router.set_assist_context(assists.ctx)
	apply_settings(_prefs)
	setup = MatchSetup.new()
	App.offline_match = false
	if App.settings != null:
		SettingsApplier.apply_game_speed(App.settings.snapshot(), false)   # A11Y-15: online runs at full speed
	return Result.success()


## Leaves the match and closes the transport.
func leave() -> void:
	if client != null:
		client.leave()
	if _transport != null and _transport.has_method(&"shutdown"):
		_transport.call(&"shutdown")


func _exit_tree() -> void:
	leave()


func _process(delta: float) -> void:
	advance(delta)


func advance(delta: float) -> void:
	if client == null or outcome != &"":
		return
	_acc += delta
	var n: int = 0
	while _acc >= _period and n < MAX_CATCH_UP:
		_acc -= _period
		tick_once()
		n += 1
	if _acc >= _period:
		_acc = fmod(_acc, _period)


func tick_once() -> void:
	if client == null or outcome != &"":
		return
	router.poll_gestures(Time.get_ticks_msec())
	router.emit_rts_tick(_period)
	_pending = null
	var _emitted: bool = router.emit_tick()
	if _pending != null and possessed_id != 0:
		client.set_pilot_input(_pending)
	client.tick()
	_drain()
	if client.state == ClientSession.State.LOADING and not _ground.is_loaded():
		_load_map()
	elif client.state == ClientSession.State.PLAYING and not _ready_to_play:
		_ready_to_play = true
		router.set_mode(InputRouter.Mode.RTS)
		online_ready.emit()
	if _ready_to_play:
		_follow(_net_possessed())
		_check_refused()
		ticked.emit(tick())
	_check_end()


func is_running() -> bool:
	return _ready_to_play


func start(_setup: MatchSetup, _content_set: ContentSet, _debug_commands: bool = false) -> Result:
	return Result.failure(ERR_UNAVAILABLE, "an online match is joined, not started")


func session() -> ServerSession:
	return null


func world() -> SimWorld:
	return null


func view() -> SimView:
	return client.view()


func terrain() -> Terrain:
	return _ground


func events() -> Array[SimEvent]:
	return _events


func tick() -> int:
	return client.view().tick()


func removed_is_death(id: int) -> bool:
	return _dead.has(id)


## The possessed ship comes from the prediction (R0 C1-07); anything else, and a unit the prediction gives no state for
## (NET-68: ground units and towers), from the two-tick interpolation of the view.
func render_pose(a: float) -> Transform3D:
	var p: Prediction = client.prediction if client != null else null
	if p != null and p.flying() and p.entity == possessed_id and p.ring.has(p.newest):
		var s: ShipState = p.render_state(a)
		if s != null:
			return Transform3D(Basis(s.fwd.cross(s.up), s.up, -s.fwd), s.p)
	return super(a)


## POSSESS is only sent here: a refusal (COMMAND_RESULT, or no answer) comes back through `possess_rejected`.
func possess(id: int) -> CommandResult:
	_asked = id
	return super(id)


## Commands go to the server; ACCEPTED means sent, not applied.
func submit(cmd: Command) -> CommandResult:
	var r: CommandResult = CommandResult.new()
	if client == null or outcome != &"" or not _ready_to_play:
		r.code = CommandResult.Code.REJECTED_PHASE
		return r
	cmd.player = setup.local_slot
	client.send_command(cmd)
	return r


func is_paused() -> bool:
	return false


func set_paused(_on: bool) -> void:
	pass


func save_bytes() -> PackedByteArray:
	return PackedByteArray()


func save_file(_path: String) -> Error:
	return ERR_UNAVAILABLE


func load_bytes(_bytes: PackedByteArray, _content_set: ContentSet) -> Result:
	return Result.failure(ERR_UNAVAILABLE, "online matches are not loaded")


func load_file(_path: String, content: ContentSet) -> Result:
	return load_bytes(PackedByteArray(), content)


func _platform() -> int:
	match OS.get_name():
		"Windows":
			return Protocol.Platform.WIN
		"Android":
			return Protocol.Platform.ANDROID
		"Web":
			return Protocol.Platform.WEB
	return Protocol.Platform.LINUX


func _on_lost(_conn: int, why: int) -> void:
	_lost_reason = why


func _drain() -> void:
	_events.clear()
	for w: WireEvent in client.events:
		var e: SimEvent = NetEventAdapter.to_sim(w, client.view())
		if (e.kind == SimEvent.Kind.DEATH or e.kind == SimEvent.Kind.STRUCTURE_LOST) and e.a != 0:
			_dead[e.a] = true
		_events.append(e)


## The map WELCOME named: loaded, checked against the server's hash (an all-zero one is unchecked), then LOADED.
func _load_map() -> void:
	var w: WelcomeInfo = client.welcome
	setup = _setup_from(w)
	var id: String = w.map_id
	if not id.is_valid_ascii_identifier() or _ground.load_map(MatchWorldBuilder.map_dir(setup)) != OK:
		_end(BAD_MAP, 0)
		return
	var zero: bool = w.map_hash.count(0) == w.map_hash.size()
	if not zero and _ground.map_hash.hex_decode() != w.map_hash:
		_end(BAD_MAP, 1)
		return
	client.mark_loaded(w.map_hash)


func _setup_from(w: WelcomeInfo) -> MatchSetup:
	var s: MatchSetup = MatchSetup.new()
	s.map_id = StringName(w.map_id)
	s.local_slot = w.slot
	for k: int in w.player_slot.size():
		var d: int = w.player_doctrine[k]
		var doctrine: StringName = _content.doctrines[d].id if d >= 0 and d < _content.doctrines.size() else FALLBACK_DOCTRINE
		var _a: MatchSetup = s.add(MatchSlot.make(w.player_slot[k], w.player_team[k], doctrine, w.player_kind[k]))
	return s


## The predicted ship while flying, else the unit the server's POSSESSED / RELEASED events give this slot.
func _net_possessed() -> int:
	var p: Prediction = client.prediction
	if p.state == Prediction.State.DEAD_HOLD:
		return 0
	var ps: PlayerStateView = view().player_state(setup.local_slot)
	var id: int = ps.possessed if ps != null else 0
	if p.flying():
		id = p.entity
	return id if id != 0 and view().alive(id) else 0


## A POSSESS the prediction gave up on (refused or timed out) with the unit still not ours.
func _check_refused() -> void:
	if _asked == 0:
		return
	if possessed_id == _asked:
		_asked = 0
		return
	if client.prediction.state != Prediction.State.NONE:
		return
	var r: CommandResult = CommandResult.new()
	var owner_slot: int = view().possessor(_asked)
	r.code = CommandResult.Code.REJECTED_ALREADY_POSSESSED if owner_slot >= 0 and owner_slot != setup.local_slot else CommandResult.Code.REJECTED_NOT_POSSESSABLE
	var id: int = _asked
	_asked = 0
	possess_rejected.emit(id, r)


func _check_end() -> void:
	if outcome != &"":
		return
	if client.refuse_reason >= 0:
		_end(REFUSED, client.refuse_reason)
	elif client.end_reason >= 0:
		_end(MATCH_END, client.end_reason)
	elif _lost_reason >= 0:
		_end(LOST, _lost_reason)


## The end of the match: the router goes to MENU, a MATCH_END also reaches the drains as a `SimEvent`.
func _end(what: StringName, why: int) -> void:
	outcome = what
	reason = why
	router.set_mode(InputRouter.Mode.MENU)
	if what == MATCH_END and _ready_to_play:
		var e: SimEvent = SimEvent.new()
		e.kind = SimEvent.Kind.MATCH_END
		e.tick = tick()
		e.extra = PackedByteArray([why])
		_events = [e]
		ticked.emit(e.tick)
	match_ended.emit(what, why)
