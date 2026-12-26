class_name ReplayMatchController extends MatchController
## UX-42 (06 s8 Replays, s7.7; 04 s13.2): a `.pwr` behind the `MatchController` calls, watched only. A `ReplayReader`
## hands the file's frames, as the wire packets they hold, to a `ClientSession` with no link (`receive`), so `view()`
## is the same `NetSimView` an online spectator reads. The playhead is this node's own (play, pause, speed, seek), not
## the session clock. A seek starts a new session at the newest keyframe at or before the target and feeds it up to
## there; who possesses what is read from the event frames before that keyframe.

var client: ClientSession = null
var reader: ReplayReader = null
var playing: bool = true
var speed: float = 1.0
var playhead: float = 0.0
var names: Dictionary = {}                 ## slot -> the recorded player name

var _ground: Terrain = Terrain.new()
var _welcome: PackedByteArray = PackedByteArray()
var _events: Array[SimEvent] = []
var _paused_menu: bool = false
var _start: int = 0
var _end: int = 0


func _init() -> void:
	super()
	set_physics_process(false)


## Opens `path` and shows its first frames. ERR_FILE_UNRECOGNIZED: recorded by another version or content (06 s8
## INCOMPATIBLE_VERSION); ERR_FILE_CORRUPT: unreadable.
func open_replay(path: String, content: ContentSet) -> Result:
	var r: ReplayReader = ReplayReader.new(content.rules.gravity, content.rules.tick_hz)
	var status: int = r.open(path)
	if status == ReplayFormat.Status.UNSUPPORTED_VERSION:
		return Result.failure(ERR_FILE_UNRECOGNIZED, "replay of another version")
	if status != ReplayFormat.Status.OK and status != ReplayFormat.Status.RECOVERED:
		return Result.failure(ERR_FILE_CORRUPT, "unreadable replay: %d" % status)
	if r.header.protocol_version != Protocol.PROTOCOL_VERSION or r.header.content_hash != content.content_hash:
		return Result.failure(ERR_FILE_UNRECOGNIZED, "replay of another version or content")
	setup = _setup_of(r.header, content)
	if _ground.load_map(MatchWorldBuilder.map_dir(setup)) != OK:
		return Result.failure(ERR_FILE_UNRECOGNIZED, "replay map missing")
	reader = r
	_content = content
	spectating = true
	_period = 1.0 / float(content.rules.tick_hz)
	_welcome = SessionCodec.encode_welcome(_welcome_of(r.header))
	_start = maxi(r.peek_tick(), 0)
	_end = r.ended_tick if r.has_footer and r.ended_tick > 0 else (r.index_tick[r.index_tick.size() - 1] if not r.index_tick.is_empty() else _start)
	_new_client()
	playhead = float(_start)
	_feed(floori(playhead) + ClientClock.INTERP_DELAY_TICKS)
	_events.clear()
	_sample()
	App.offline_match = false
	router.set_mode(InputRouter.Mode.RTS)
	return Result.success()


func _setup_of(h: ReplayHeader, content: ContentSet) -> MatchSetup:
	var s: MatchSetup = MatchSetup.new()
	s.map_id = StringName(h.map_id)
	s.seed_value = h.seed_value
	s.local_slot = Protocol.SLOT_SPECTATOR
	names = {}
	for k: int in h.player_count():
		var d: int = h.doctrine[k]
		var doctrine: StringName = content.doctrines[d].id if d >= 0 and d < content.doctrines.size() else &""
		var _a: MatchSetup = s.add(MatchSlot.make(h.slot[k], h.team[k], doctrine, h.kind[k]))
		names[h.slot[k]] = h.player_name[k]
	var _b: MatchSetup = s.add(MatchSlot.make(Protocol.SLOT_SPECTATOR, 0, &"", PlayerTable.KIND_OPEN))   # the viewer
	return s


func _welcome_of(h: ReplayHeader) -> WelcomeInfo:
	var w: WelcomeInfo = WelcomeInfo.new()
	w.slot = Protocol.SLOT_SPECTATOR
	w.team = Protocol.SLOT_SPECTATOR
	var _z: int = w.secret.resize(Protocol.SECRET_BYTES)
	w.map_id = h.map_id
	w.map_hash = h.map_hash.duplicate()
	var _r: int = w.map_hash.resize(Protocol.HASH_BYTES)
	for k: int in h.player_count():
		w.add_player(h.slot[k], h.team[k], h.kind[k], h.doctrine[k], h.input_class[k], h.player_name[k])
	return w


func _new_client() -> void:
	client = ClientSession.new(Transport.new(), Protocol.SLOT_SPECTATOR)
	client.configure(_content, _ground)
	client.receive(Protocol.CH_CONTROL, _welcome)
	client.mark_loaded(client.welcome.map_hash)


## Every frame up to `tick` into the session; their events are appended to `_events`.
func _feed(tick_to: int) -> void:
	client.clock.clock = float(tick_to)
	while not reader.at_end() and reader.peek_tick() <= tick_to:
		if reader.next_frame(false) == ReplayReader.NO_FRAME:
			break
		for p: PackedByteArray in reader.packets:
			client.receive(maxi(Protocol.channel_of(p[0]), 0), p)
		for w: WireEvent in client.events:
			_events.append(NetEventAdapter.to_sim(w, client.view()))
		client.events.clear()


func _sample() -> void:
	client.view().sample(playhead)


func _process(delta: float) -> void:
	advance(delta)


func _physics_process(_delta: float) -> void:
	pass


func advance(delta: float) -> void:
	if reader == null or _paused_menu:
		return
	_acc += delta
	var n: int = 0
	while _acc >= _period and n < MAX_CATCH_UP:
		_acc -= _period
		tick_once()
		n += 1
	if _acc >= _period:
		_acc = fmod(_acc, _period)


## One 30 Hz step: the playhead moves `speed` ticks (none while paused or at the end) and the input is polled.
func tick_once() -> void:
	if reader == null or _paused_menu:
		return
	router.poll_gestures(Time.get_ticks_msec())
	router.emit_rts_tick(_period)
	_events.clear()
	if playing and not at_end():
		playhead = minf(playhead + speed, float(_end))
		_feed(floori(playhead) + ClientClock.INTERP_DELAY_TICKS)
		_sample()
	ticked.emit(tick())


func at_end() -> bool:
	return playhead >= float(_end)


## Play / pause; play at the end starts over.
func toggle_play() -> void:
	if at_end():
		seek_to(float(_start))
		playing = true
	else:
		playing = not playing


func cycle_speed(direction: int) -> void:
	var next: float = SpectatorModel.next_speed(speed)
	if direction < 0:
		while not is_equal_approx(SpectatorModel.next_speed(next), speed):
			next = SpectatorModel.next_speed(next)
	speed = next


func seek_by(seconds: float) -> void:
	seek_to(playhead + seconds / _period)


## Jumps to `target` (clamped to the file): no events of the skipped span are replayed.
func seek_to(target: float) -> void:
	if reader == null:
		return
	var to: int = clampi(floori(target), _start, _end)
	var key: int = reader.seek_keyframe(to)
	if key < 0:
		key = _start
		reader.rewind()
	var flown: Dictionary = _possessions_before(key)
	if reader.seek_keyframe(to) < 0:
		reader.rewind()
	_new_client()
	_feed(to)
	for index: int in flown:
		var slot: int = flown[index]
		client.view().set_possessor(index, slot)
	playhead = float(to)
	_feed(to + ClientClock.INTERP_DELAY_TICKS)
	_events.clear()
	_sample()


## {roster index -> player slot} of the POSSESSED / RELEASED events recorded before `tick_to`.
func _possessions_before(tick_to: int) -> Dictionary:
	var out: Dictionary = {}
	var found: Array[WireEvent] = []
	reader.rewind()
	while not reader.at_end() and reader.peek_tick() < tick_to:
		var type: int = reader.next_frame(false)
		if type == ReplayReader.NO_FRAME:
			break
		if type != ReplayFormat.FrameType.EVENTS:
			continue
		for p: PackedByteArray in reader.packets:
			found.clear()
			var _n: int = EventCodec.decode(p, found)
			for e: WireEvent in found:
				if e.kind == Protocol.EventKind.POSSESSED:
					out[e.v[0]] = e.v[1]
				elif e.kind == Protocol.EventKind.RELEASED:
					var _r: bool = out.erase(e.v[0])
	return out


func position_s() -> float:
	return (playhead - float(_start)) * _period


func length_s() -> float:
	return float(_end - _start) * _period


func is_running() -> bool:
	return reader != null


func start(_setup: MatchSetup, _content_set: ContentSet, _debug_commands: bool = false) -> Result:
	return Result.failure(ERR_UNAVAILABLE, "a replay is opened, not started")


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


func submit(_cmd: Command) -> CommandResult:
	var r: CommandResult = CommandResult.new()
	r.code = CommandResult.Code.REJECTED_NO_RIGHTS
	return r


func is_paused() -> bool:
	return _paused_menu


func set_paused(on: bool) -> void:
	if reader == null or on == _paused_menu:
		return
	_paused_menu = on
	_acc = 0.0
	router.set_mode(InputRouter.Mode.MENU if on else InputRouter.Mode.RTS)
	paused_changed.emit(on)


func save_bytes() -> PackedByteArray:
	return PackedByteArray()


func save_file(_path: String) -> Error:
	return ERR_UNAVAILABLE


func load_bytes(_bytes: PackedByteArray, _content_set: ContentSet) -> Result:
	return Result.failure(ERR_UNAVAILABLE, "a replay is not a save")


func load_file(_path: String, content: ContentSet) -> Result:
	return load_bytes(PackedByteArray(), content)
