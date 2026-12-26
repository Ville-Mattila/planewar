class_name MissionMatchController extends MatchController
## APP-03: the offline match of a campaign mission. It is `MatchController` with a `MissionSession` around each tick:
## the world is built from the mission, a save carries the mission block and a load restores it. `MatchRequest` picks it
## for a mission and for a save that has one.

var mission: MissionSession = null


func _init() -> void:
	super()
	var _a: int = ticked.connect(_on_step)   # first listener: the mission is up to date before anyone else reads the tick


func start(p_setup: MatchSetup, content: ContentSet, debug_commands: bool = false) -> Result:
	if mission == null:
		return Result.failure(ERR_UNCONFIGURED, "no mission")
	var w: SimWorld = mission.build_world(p_setup, content, debug_commands)
	if w == null:
		return Result.failure(ERR_CANT_CREATE, mission.last_error)
	var d: AiDriver = MatchWorldBuilder.make_driver(p_setup, content, w)
	if d == null or not mission.register(d):
		return Result.failure(ERR_CANT_CREATE, MatchWorldBuilder.last_error if d == null else mission.last_error)
	MatchWorldBuilder.register_kit_units(w, d)
	_adopt(p_setup, content, w, d)
	mission.begin(self, content)
	return Result.success()


func load_bytes(bytes: PackedByteArray, content: ContentSet) -> Result:
	var s: MatchSave = MatchSave.unpack(bytes)
	if s == null or s.mission.is_empty():
		return Result.failure(ERR_FILE_CORRUPT, "not a mission save")
	var assists: Array = s.mission.get("assists", [])
	var loaded: MissionSession = MissionSession.open(StringName(str(s.mission.get("id", ""))), PackedStringArray(assists))
	if loaded == null:
		return Result.failure(ERR_FILE_NOT_FOUND, "the mission of this save is not installed")
	if str(s.mission.get("hash", "")) != MissionCatalog.hash_of(loaded.id):
		return Result.failure(ERR_FILE_UNRECOGNIZED, "the mission changed since this save")
	var d: AiDriver = AiSession.make(content, _terrain_for(s.setup), MatchWorldBuilder.map_dir(s.setup), Rng.new(s.setup.seed_value), s.setup.teams())
	if d == null or not loaded.scripts(d):
		return Result.failure(ERR_CANT_CREATE, AiSession.last_error if d == null else loaded.last_error)
	var w: SimWorld = SimWorld.deserialize(s.world_bytes, content, d)
	if w == null:
		return Result.failure(ERR_FILE_CORRUPT, "world bytes refused: status %d" % SimSerialize.check_content(s.world_bytes, content))
	mission = loaded
	_adopt(s.setup, content, w, d)
	if not mission.resume(self, content, s.mission):
		return Result.failure(ERR_FILE_CORRUPT, mission.last_error)
	return Result.success()


func save_bytes() -> PackedByteArray:
	return MatchSave.pack(setup, tick(), world().serialize(), mission.save_block())


func tick_once() -> void:
	if not is_running() or is_paused():
		return
	mission.before_step(self)
	super()


func possess(id: int) -> CommandResult:
	var r: CommandResult = super(id)
	if r.code == CommandResult.Code.ACCEPTED:
		mission.on_possess()
	return r


func release() -> CommandResult:
	var r: CommandResult = super()
	if r.code == CommandResult.Code.ACCEPTED:
		mission.on_release()
	return r


func _on_step(_tick: int) -> void:
	mission.after_step(self)
