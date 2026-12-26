class_name MatchRequest extends RefCounted
## APP-04: the one description of "a match to start", from any source. Build one with `skirmish`, `saved` or `online`
## and hand it to `MatchFlow.launch`: LOADING and MATCH do the rest. A mission (APP-03, `MissionEntry.request`) is a
## `skirmish` request with its own `MatchSetup` and `mission`; the lobby (UX-26) is an `online` request.

enum Source { NEW, SAVED, ONLINE, REPLAY }

var source: Source = Source.NEW
var setup: MatchSetup = null              ## NEW: the match to build
var save_path: String = ""                ## SAVED: a `MatchSave` file; REPLAY (UX-42): a `.pwr`
var transport: Transport = null           ## ONLINE: the first connection
var connectors: Array[Callable] = []      ## ONLINE: each () -> Transport, the reconnect attempts (04 s5.7)
var slot: int = 0                         ## ONLINE: player slot
var join_token: PackedByteArray = PackedByteArray()   ## ONLINE: sent once, never logged; dropped by `open`
var role: int = Protocol.Role.PLAYER      ## ONLINE: PLAYER, or SPECTATOR (UX-42; slot `Protocol.SLOT_SPECTATOR`)
var debug_commands: bool = false          ## NEW: DEBUG_SPAWN / DEBUG_SET (dev and tests only)
var mission: MissionSession = null        ## NEW: a campaign mission (APP-03); a save names its own
var prepare: Callable = Callable()        ## Callable(MatchController) -> Result, after start / load / join, before the view


static func skirmish(p_setup: MatchSetup) -> MatchRequest:
	var r: MatchRequest = MatchRequest.new()
	r.setup = p_setup
	return r


static func saved(path: String) -> MatchRequest:
	var r: MatchRequest = MatchRequest.new()
	r.source = Source.SAVED
	r.save_path = path
	return r


static func replay(path: String) -> MatchRequest:
	var r: MatchRequest = MatchRequest.new()
	r.source = Source.REPLAY
	r.save_path = path
	return r


static func online(p_transport: Transport, p_slot: int, token: PackedByteArray, p_connectors: Array[Callable] = []) -> MatchRequest:
	var r: MatchRequest = MatchRequest.new()
	r.source = Source.ONLINE
	r.transport = p_transport
	r.slot = p_slot
	r.join_token = token
	r.connectors = p_connectors
	return r


## UX-42: an online join that only watches (the token's role is SPECTATOR).
static func watch(p_transport: Transport, token: PackedByteArray, p_connectors: Array[Callable] = []) -> MatchRequest:
	var r: MatchRequest = online(p_transport, Protocol.SLOT_SPECTATOR, token, p_connectors)
	r.role = Protocol.Role.SPECTATOR
	return r


## The map this match plays, &"" when only the server knows it (online) or the save cannot be read.
func map_id() -> StringName:
	match source:
		Source.NEW:
			return setup.map_id if setup != null else &""
		Source.SAVED:
			var s: MatchSave = _read_save()
			return s.setup.map_id if s != null else &""
		Source.REPLAY:
			var r: ReplayReader = ReplayReader.new()
			var status: int = r.open(save_path)
			var ok: bool = status == ReplayFormat.Status.OK or status == ReplayFormat.Status.RECOVERED
			return StringName(r.header.map_id) if ok else &""
	return &""


func make_controller() -> MatchController:
	if source == Source.REPLAY:
		return ReplayMatchController.new()
	if source == Source.ONLINE:
		return OnlineMatchController.new()
	var saved_one: MatchSave = _read_save() if source == Source.SAVED else null
	if mission == null and (saved_one == null or saved_one.mission.is_empty()):
		return MatchController.new()
	var mc: MissionMatchController = MissionMatchController.new()
	mc.mission = mission
	return mc


func _read_save() -> MatchSave:
	return MatchSave.unpack(FileAccess.get_file_as_bytes(save_path)) if FileAccess.file_exists(save_path) else null


## Starts, loads or joins on `controller` (made by `make_controller`, already in the tree), then runs `prepare`.
func open(controller: MatchController, content: ContentSet) -> Result:
	var res: Result
	match source:
		Source.NEW:
			res = controller.start(setup, content, debug_commands)
		Source.SAVED:
			res = controller.load_file(save_path, content)
		Source.ONLINE:
			res = (controller as OnlineMatchController).join(content, transport, slot, join_token, connectors, role)
			join_token = PackedByteArray()
		Source.REPLAY:
			res = (controller as ReplayMatchController).open_replay(save_path, content)
	if res.ok and prepare.is_valid():
		res = prepare.call(controller)
	return res
