class_name MissionSession extends RefCounted
## APP-03 (R0 B.41 A-196, GD-30): the host side of one campaign mission in one match: `MissionSpawner`, `MissionRuntime`,
## the bot scripts and their pings, the player's `trainer`, the onboarding prompter and the mission block of the save.
## Order: `build_world` -> `register` -> (kit units, adopt) -> `begin`; each tick `before_step`, step, `after_step`.
## A load: `scripts` before `SimWorld.deserialize`, then `resume`. It places nothing between a step and a save.

const TRAINER: StringName = &"trainer"   ## the entry the player flies (GD-30)
const NO_END: int = -2                    ## `sim_winner` while the sim has sent no MATCH_END

var id: StringName = &""                 ## the mission file stem
var def: MissionDef = null
var assists: PackedStringArray = PackedStringArray()
var spawner: MissionSpawner = null
var runtime: MissionRuntime = null
var prompter: OnboardingPrompter = null  ## null: this mission has no onboarding beats
var funnel: FunnelLog = FunnelLog.new()
var last_error: String = ""
var trainer_id: int = 0                  ## the newest trainer the host has dealt with (possessed or offered)
var offer_id: int = 0                    ## a new trainer the player may take; 0 = none
var released: bool = false               ## the player released on purpose and has possessed nothing since
var sim_winner: int = NO_END

var _director: ScriptedDirector = null
var _pings: Array[Dictionary] = []
var _dialogue: PackedStringArray = PackedStringArray()


## The session of the mission `p_id` ("m1" or a file stem); null when there is no file or it has errors.
static func open(p_id: StringName, p_assists: PackedStringArray = PackedStringArray()) -> MissionSession:
	var d: MissionDef = MissionCatalog.load_def(p_id)
	if d == null or not d.is_valid():
		Log.warn(&"mission", "mission %s: %s" % [p_id, "no file" if d == null else d.errors[0]])
		return null
	var s: MissionSession = MissionSession.new()
	s.id = MissionCatalog.stem_of(p_id)
	s.def = d
	s.assists = p_assists
	return s


## A new match's world with the kits and the untimed entries; null with `last_error` set.
func build_world(setup: MatchSetup, content: ContentSet, debug_commands: bool) -> SimWorld:
	var w: SimWorld = MatchWorldBuilder.build_world(setup, content, debug_commands, def)
	if w == null:
		last_error = MatchWorldBuilder.last_error
		return null
	spawner = _make_spawner(setup, content, w)
	if not spawner.place_start(w):
		last_error = spawner.last_error
		return null
	return w


## Bot scripts, then the bots of the mission's `bots` rows; before `register_kit_units` (GD-30).
func register(d: AiDriver) -> bool:
	if not scripts(d):
		return false
	for bot: Variant in def.bots:
		var row: Dictionary = bot
		d.add_bot(roundi(Def.num(row["slot"])), StringName(str(row["difficulty"])))
	return true


## Binds the bot scripts; a load calls only this, before `SimWorld.deserialize` (AI-34).
func scripts(d: AiDriver) -> bool:
	for bot: Variant in def.bots:
		var row: Dictionary = bot
		if row.has("script") and not d.set_bot_script(roundi(Def.num(row["slot"])), StringName(str(row["script"]))):
			last_error = "unknown bot script %s" % str(row["script"])
			return false
	return true


## A new match, before the first step: the tags, the runtime, the prompter.
func begin(mc: MatchController, content: ContentSet) -> void:
	_director = _director_of(mc.ai())
	spawner.start_tags(_director)
	_make_runtime(mc.world(), content)
	runtime.set_assists(assists)
	_make_prompter(mc)
	if prompter != null:
		prompter.start()


## A loaded match: no `spawn_placed` and no `set_tag`; false with `last_error` for a block that is not this mission's.
func resume(mc: MatchController, content: ContentSet, block: Dictionary) -> bool:
	spawner = _make_spawner(mc.setup, content, mc.world())
	_make_runtime(mc.world(), content)
	var state: Variant = block.get("spawner")
	var bytes: PackedByteArray = Marshalls.base64_to_raw(str(block.get("runtime", "")))
	var spawned: Dictionary = state if state is Dictionary else {}
	if not spawner.restore(spawned) or not runtime.deserialize(bytes):
		last_error = "the mission block of the save does not fit mission %s" % id
		return false
	_director = _director_of(mc.ai())
	spawner.resume_tags(_director)
	trainer_id = roundi(Def.num(block.get("trainer", 0)))
	offer_id = roundi(Def.num(block.get("offer", 0)))
	released = block.get("released") == true
	sim_winner = roundi(Def.num(block.get("sim_winner", NO_END)))
	_make_prompter(mc)
	var saved: Variant = block.get("prompts")
	var prompts: Dictionary = saved if saved is Dictionary else {}
	if prompter != null and not prompter.from_state(prompts):
		prompter.start()
	return true


## The save's `mission` block (A-196 (4)); JSON-safe.
func save_block() -> Dictionary:
	var out: Dictionary = {"id": String(id), "hash": MissionCatalog.hash_of(id), "assists": Array(assists), "spawner": spawner.save_state(),
			"runtime": Marshalls.raw_to_base64(runtime.serialize()), "trainer": trainer_id, "offer": offer_id,
			"released": released, "sim_winner": sim_winner}
	if prompter != null:
		out["prompts"] = prompter.to_state()
	return out


## Immediately before the step: due entries, then the trainer (GD-30).
func before_step(mc: MatchController) -> void:
	spawner.place_due(mc.world())
	_deal_trainer(mc)


## Right after the step's events are drained.
func after_step(mc: MatchController) -> void:
	var events: Array[SimEvent] = mc.events()
	for e: SimEvent in events:
		if e.kind == SimEvent.Kind.MATCH_END:
			sim_winner = e.a
	runtime.on_tick(mc.view(), events)
	spawner.after_tick(mc.world(), runtime.objective_states())
	_dialogue.append_array(runtime.take_dialogue())
	_pings.append_array(_director.drain_pings())
	if offer_id != 0 and (offer_id == mc.possessed_id or not mc.view().alive(offer_id)):
		offer_id = 0
	if prompter != null:
		OnboardingSignals.feed(prompter, events, mc.view(), mc.local_slot())
		OnboardingBridge.sync(prompter, runtime.objective_states(), MissionRuntime.Result.RUNNING)


## The runtime's verdict; a sim MATCH_END it did not decide ends the mission by the winning team.
func result() -> MissionRuntime.Result:
	if runtime == null:
		return MissionRuntime.Result.RUNNING
	if runtime.result() != MissionRuntime.Result.RUNNING or sim_winner == NO_END:
		return runtime.result()
	return MissionRuntime.Result.WON if sim_winner == def.team_of(def.player_slot) else MissionRuntime.Result.LOST


## The player possessed something / released on purpose.
func on_possess() -> void:
	released = false


func on_release() -> void:
	released = true


## The player takes the offered trainer.
func take_offer(mc: MatchController) -> bool:
	if offer_id == 0:
		return false
	var r: CommandResult = mc.possess(offer_id)
	if r.code != CommandResult.Code.ACCEPTED:
		return false
	offer_id = 0
	return true


## Director pings since the last call: `{slot, ping, dir}`.
func take_pings() -> Array[Dictionary]:
	var out: Array[Dictionary] = _pings
	_pings = []
	return out


## Dialogue keys fired since the last call.
func take_dialogue() -> PackedStringArray:
	var out: PackedStringArray = _dialogue
	_dialogue = PackedStringArray()
	return out


## The first fly-through objective, null when the mission has none.
func gate_objective() -> ObjectiveState:
	for o: ObjectiveState in runtime.objective_states():
		if o.kind == &"REACH_GATES":
			return o
	return null


## Its gates as world points, in order (`features` names or `points`, as `MissionRuntime` reads them).
func gate_points(o: ObjectiveState) -> PackedVector3Array:
	var out: PackedVector3Array = PackedVector3Array()
	var places: Dictionary = spawner.features()
	var names: Array = o.params.get("features", [])
	for n: Variant in names:
		var at: Vector3 = places.get(StringName(str(n)), Vector3.ZERO)
		var _a: bool = out.append(at)
	var points: Array = o.params.get("points", [])
	for p: Variant in points:
		var a: Array = p
		var _b: bool = out.append(Vector3(Def.num(a[0]), Def.num(a[1]), Def.num(a[2])))
	return out


## The living entity of the entry tagged `trainer`, 0 none.
func trainer_entity(view: SimView) -> int:
	for i: int in def.entities.size():
		var entry: Dictionary = def.entities[i]
		if StringName(str(entry.get("tag", ""))) == TRAINER:
			var e: int = spawner.entity_id(i)
			return e if e != EntityId.NULL_ID and view.alive(e) else 0
	return 0


# Possess the first trainer and a new one that replaces a lost one; never take the player out of another unit or undo a
# release: then only offer it.
func _deal_trainer(mc: MatchController) -> void:
	var now: int = trainer_entity(mc.view())
	if now == 0 or now == trainer_id:
		return
	var first: bool = trainer_id == 0
	trainer_id = now
	if not first and (released or (mc.possessed_id != 0 and mc.possessed_id != now)):
		offer_id = now
		return
	offer_id = 0
	var r: CommandResult = mc.possess(now)
	if r.code != CommandResult.Code.ACCEPTED:
		offer_id = now


func _make_spawner(setup: MatchSetup, content: ContentSet, w: SimWorld) -> MissionSpawner:
	return MissionSpawner.new(def, MatchWorldBuilder.map_features(setup), content, w.terrain())


func _make_runtime(w: SimWorld, content: ContentSet) -> void:
	runtime = MissionRuntime.new(def, MissionSink.new(w))
	runtime.set_def_resolver(func(name: StringName) -> int: return content.entity_index.get(name, -1))
	runtime.set_features(spawner.features())


func _make_prompter(mc: MatchController) -> void:
	prompter = null
	if not OnboardingBeats.mission_ids().has(def.id):
		return
	var band: StringName = App.prefs.age_band() if App.prefs != null else &""
	funnel.permitted = band == AgeBand.name_of(AgeBand.Band.AGE_16_17) or band == AgeBand.name_of(AgeBand.Band.ADULT)
	prompter = OnboardingPrompter.new(def.id, funnel, mc.router.input_class())


static func _director_of(d: AiDriver) -> ScriptedDirector:
	return (d.bot_brain() as CommanderBrain).director
