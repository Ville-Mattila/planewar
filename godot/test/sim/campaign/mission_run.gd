class_name MissionRun extends RefCounted
## GD-30: runs a shipped mission headless in the order the match host must keep (R0 A-196, mission_spawner.gd): kits and
## untimed entries, the shipped driver with each bot's script and tier, the mission runtime; each tick `place_due`, the
## player's Commands, `step`, drain, `on_tick`, `after_tick`. The player possesses the entry tagged `trainer` before the
## first step and again after it is placed anew. Player actions are Commands and PilotInputs only.

const HZ: int = 30
const DIR: String = "res://content/campaign/"
const TRAINER: StringName = &"trainer"
const NONE: int = EntityId.NULL_ID

var content: ContentSet = Ai16Kit.content()
var mission: MissionDef
var setup: MatchSetup = MatchSetup.new()
var w: SimWorld
var d: AiDriver
var rt: MissionRuntime
var sp: MissionSpawner
var slot: int = 0
var assists: PackedStringArray = PackedStringArray()
var auto_possess: bool = true             ## false: the script has the player elsewhere (a tower), so no re-possess
var debug: bool = false                   ## set before start(): allows kill() (DEBUG_SET), for the fail conditions
var lag_ticks: int = 0                    ## a slow player: the trigger and the bomb release come this many ticks late
var pause_s: float = 0.0                  ## a slow player: seconds of reading before each beat
var crash_at: StringName = &""            ## the beat at which the player loses the ship once (needs `debug`)
var ground_hits: int = 0                  ## times the possessed Dart met the ground at speed (BUG-10 will make it hurt)
var events: Array[SimEvent] = []          ## the last tick's
var log: PackedInt32Array = PackedInt32Array()   ## per SimEvent.Kind: how often it happened
var _trainer_seen: int = NONE
var _buttons: PackedInt32Array = PackedInt32Array()
var _hit_tick: int = -HZ


static func load_mission(id: String) -> MissionDef:
	return MissionDef.from_json(FileAccess.get_file_as_string(DIR + id + ".json"))


## "" on success, else why the mission did not start.
func start(id: String, enabled_assists: PackedStringArray = PackedStringArray(), seed_no: int = 1) -> String:
	mission = load_mission(id)
	if not mission.is_valid():
		return str(mission.errors)
	assists = enabled_assists
	slot = mission.player_slot
	setup.map_id = mission.map
	setup.mode = &"campaign"
	setup.seed_value = seed_no
	for i: int in mission.teams.size():
		for s: Variant in mission.teams[i] as Array:
			var n: int = roundi(Def.num(s))
			var bot: Dictionary = _bot(n)
			var kind: int = PlayerTable.KIND_HUMAN if n == slot else PlayerTable.KIND_BOT
			var _a: MatchSetup = setup.add(MatchSlot.make(n, i, StringName(str(bot.get("doctrine", ""))), kind,
					StringName(str(bot.get("difficulty", "easy")))))
	w = MatchWorldBuilder.build_world(setup, content, debug, mission)
	if w == null:
		return MatchWorldBuilder.last_error
	sp = MissionSpawner.new(mission, MatchWorldBuilder.map_features(setup), content, w.terrain())
	if not sp.place_start(w):
		return sp.last_error
	d = MatchWorldBuilder.make_driver(setup, content, w)
	if d == null:
		return MatchWorldBuilder.last_error
	for bot: Variant in mission.bots:
		var row: Dictionary = bot
		var n: int = roundi(Def.num(row["slot"]))
		if row.has("script") and not d.set_bot_script(n, StringName(str(row["script"]))):
			return "script %s" % str(row["script"])
		d.add_bot(n, StringName(str(row["difficulty"])))
	MatchWorldBuilder.register_kit_units(w, d)
	w.set_ai_hook(d)
	sp.start_tags(director())
	if ContentDB.scoring == null:
		var _l: Result = ContentDB.load_all()     # as the app's boot has done before a match (A-221 reads scoring.json)
	rt = MissionRuntime.new(mission, MissionSinkSpy.new())
	rt.set_def_resolver(func(name: StringName) -> int: return content.entity_index.get(name, -1))
	rt.set_features(sp.features())
	rt.set_assists(assists)
	_possess_trainer()
	return ""


func director() -> ScriptedDirector:
	return (d.bot_brain() as CommanderBrain).director


## One match tick with the player's `input` (null: the stick is at rest or nothing is possessed).
func tick(input: PilotInput = null) -> void:
	sp.place_due(w)
	_possess_trainer()
	if lag_ticks > 0 and input != null:
		var _q: bool = _buttons.push_back(input.buttons)
		input.buttons = 0
		if _buttons.size() > lag_ticks:
			input.buttons = _buttons[0]
			_buttons.remove_at(0)
	if input != null:
		var _p: CommandResult = w.apply_command(Command.pilot(slot, w.tick() + 1, input))
	w.step()
	events = w.drain_events()
	for e: SimEvent in events:
		if log.size() <= e.kind:
			var _r: int = log.resize(e.kind + 1)
		log[e.kind] += 1
	rt.on_tick(w.view(), events)
	sp.after_tick(w, rt.objective_states())
	_watch_ground()


## Kills `id` at the next tick (`debug` runs only); false when the sim refused.
func kill(id: int) -> bool:
	var code: int = command(CommandPayload.debug_set(slot, id, CommandPayload.SET_KILL, 0.0))
	tick()
	return code == CommandResult.Code.ACCEPTED


func idle(seconds: float) -> void:
	for _i: int in roundi(seconds * HZ):
		tick()


func running() -> bool:
	return rt.result() == MissionRuntime.Result.RUNNING


func seconds() -> float:
	return float(w.tick()) / float(HZ)


func command(cmd: Command) -> int:
	return w.apply_command(cmd).code


func view() -> SimView:
	return w.view()


func objective(oid: StringName) -> ObjectiveState:
	for o: ObjectiveState in rt.objective_states():
		if o.id == oid:
			return o
	return null


func done(oid: StringName) -> bool:
	return objective(oid).status == ObjectiveState.Status.DONE


## Id of the living entity of the entry tagged `tag`, NONE otherwise.
func tagged(tag: StringName) -> int:
	for i: int in mission.entities.size():
		if StringName(str((mission.entities[i] as Dictionary).get("tag", ""))) == tag:
			var id: int = sp.entity_id(i)
			return id if id != NONE and view().alive(id) else NONE
	return NONE


func def_id(name: StringName) -> int:
	return content.entity_index.get(name, -1)


## Living entities of `def` owned by `owner`, in id order.
func units(def: StringName, owner: int) -> PackedInt32Array:
	var v: SimView = view()
	var out: PackedInt32Array = PackedInt32Array()
	for id: int in v.ships() + v.structures() + _ground():
		if v.alive(id) and v.owner(id) == owner and v.def_id(id) == def_id(def):
			var _a: bool = out.push_back(id)
	out.sort()
	return out


## The unit the player possesses now, NONE when none.
func possessed() -> int:
	var v: SimView = view()
	for id: int in v.ships() + v.structures():
		if v.alive(id) and v.possessor(id) == slot:
			return id
	return NONE


func _watch_ground() -> void:
	var id: int = possessed()
	var v: SimView = view()
	if id == NONE or v.def_id(id) != def_id(&"dart") or v.dock_state(id) != 0 or v.vel(id).length() < 25.0:
		return
	var p: Vector3 = v.pos(id)
	if p.length() - Sphere.PLANET_RADIUS - w.terrain().height_at(p.normalized()) < v.radius(id):
		ground_hits += 1 if w.tick() - _hit_tick > HZ else 0
		_hit_tick = w.tick()


func _ground() -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	var store: EntityStore = w.store()
	for slot_no: int in store.ground:
		var _a: bool = out.push_back(store.id_of(slot_no))
	return out


func _bot(n: int) -> Dictionary:
	for bot: Variant in mission.bots:
		if roundi(Def.num((bot as Dictionary)["slot"])) == n:
			return bot
	return {}


func _possess_trainer() -> void:
	var id: int = tagged(TRAINER)
	if id == NONE or id == _trainer_seen:
		return
	_trainer_seen = id
	if auto_possess:
		var _r: CommandResult = w.apply_command(Command.possess(slot, id))
