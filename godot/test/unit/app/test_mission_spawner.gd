extends GdUnitTestSuite
## GD-64 (R0 B.41 A-196, A-200): a fixture mission run headless in the order the match host must keep (one team, no kit; an
## untimed base, a timed, an `after` and a `respawn_s` entry), its save and load, and the refusals of `MissionSpawner`.

const FIXTURE: String = "res://test/unit/app/gd64_mission.json"
const SCRIPT_ID: StringName = &"m05_marrow_dusk"   # bound to the player's slot, never scheduled: it puts the director's tags in the bytes
const HZ: int = 30
const TRAINER: int = 3
const MAST: int = 4
const FLYER: int = 5
const TOWER: int = 6
const NONE: int = EntityId.NULL_ID


## The match host's loop around the four parts, as A-196 orders it.
class Host extends RefCounted:
	var mission: MissionDef
	var content: ContentSet = Ai16Kit.content()
	var setup: MatchSetup = MatchSetup.new()
	var w: SimWorld
	var d: AiDriver
	var rt: MissionRuntime
	var sp: MissionSpawner
	var last: Array[SimEvent] = []

	func _init(m: MissionDef) -> void:
		mission = m
		setup.map_id = m.map
		setup.mode = &"campaign"
		var _a: MatchSetup = setup.add(MatchSlot.make(0, 0, &"", PlayerTable.KIND_HUMAN))

	func start() -> bool:
		w = MatchWorldBuilder.build_world(setup, content, true, mission)
		if w == null:
			return false
		sp = MissionSpawner.new(mission, MatchWorldBuilder.map_features(setup), content, w.terrain())
		if not sp.place_start(w):
			return false
		d = MatchWorldBuilder.make_driver(setup, content, w)
		var _s: bool = d.set_bot_script(0, SCRIPT_ID)
		MatchWorldBuilder.register_kit_units(w, d)
		w.set_ai_hook(d)
		sp.start_tags(director())
		_runtime()
		return true

	func load_from(save: Dictionary) -> bool:
		var world_bytes: PackedByteArray = save["world"]
		var rt_bytes: PackedByteArray = save["runtime"]
		var header: Dictionary = JSON.parse_string(str(save["spawner"]))
		var t: Terrain = Terrain.new()
		var _e: Error = t.load_map(MatchWorldBuilder.map_dir(setup))
		d = AiSession.make(content, t, MatchWorldBuilder.map_dir(setup), Rng.new(setup.seed_value), setup.teams())
		var _s: bool = d.set_bot_script(0, SCRIPT_ID)
		w = SimWorld.deserialize(world_bytes, content, d)
		sp = MissionSpawner.new(mission, MatchWorldBuilder.map_features(setup), content, w.terrain())
		_runtime()
		var ok: bool = rt.deserialize(rt_bytes) and sp.restore(header)
		sp.resume_tags(director())
		return ok

	func tick() -> void:
		sp.place_due(w)
		w.step()
		last = w.drain_events()
		rt.on_tick(w.view(), last)
		sp.after_tick(w, rt.objective_states())

	func run(n: int) -> void:
		for _i: int in n:
			tick()

	func save() -> Dictionary:
		return {"world": w.serialize(), "runtime": rt.serialize(), "spawner": JSON.stringify(sp.save_state())}

	func director() -> ScriptedDirector:
		return (d.bot_brain() as CommanderBrain).director

	func registered() -> int:
		return int(d.stats()["registered"])

	func kill(id: int) -> void:
		var _r: CommandResult = w.apply_command(CommandPayload.debug_set(0, id, CommandPayload.SET_KILL, 0.0))

	func _runtime() -> void:
		rt = MissionRuntime.new(mission, MissionSinkSpy.new())
		rt.set_def_resolver(func(id: StringName) -> int: return content.entity_index.get(id, -1))
		rt.set_features(sp.features())


func _mission(patch: Dictionary = {}) -> MissionDef:
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE))
	d.merge(patch, true)
	return MissionDef.from_dict(d)


func _host(patch: Dictionary = {}) -> Host:
	var h: Host = Host.new(_mission(patch))
	assert_array(h.mission.errors).is_empty()
	assert_bool(h.start()).override_failure_message(MatchWorldBuilder.last_error + (h.sp.last_error if h.sp != null else "")).is_true()
	return h


# Runs until entry `i` has an entity that is not `old`; the tick count is left on the tick that placed it.
func _run_until_placed(h: Host, i: int, old: int = NONE, limit: int = 600) -> void:
	for _k: int in limit:
		if h.sp.entity_id(i) != old:
			return
		h.tick()
	assert_bool(false).override_failure_message("entry %d was never placed" % i).is_true()


# Loads `save` into a new host and checks that both run on equal for `ticks` ticks.
func _assert_resumes(h: Host, save: Dictionary, ticks: int) -> void:
	var o: Host = Host.new(_mission())
	assert_bool(o.load_from(save)).is_true()
	assert_int(o.w.tick()).is_equal(h.w.tick())
	assert_dict(o.save()).is_equal(save)
	h.run(ticks)
	o.run(ticks)
	assert_int(o.registered()).is_equal(h.registered())
	assert_bool(o.w.serialize() == h.w.serialize()).override_failure_message("the world diverged after the load").is_true()
	assert_bool(o.rt.serialize() == h.rt.serialize()).override_failure_message("the mission diverged after the load").is_true()
	assert_dict(o.sp.save_state()).is_equal(h.sp.save_state())


func test_the_untimed_base_stands_before_step_one() -> void:
	var h: Host = _host()
	var v: SimView = h.w.view()
	assert_int(h.w.tick()).is_equal(0)
	assert_int(h.w.store().live_count()).is_equal(3 + _neutral(h.w))                # no kit: Core, pad, Dart
	var core: int = h.sp.entity_id(0)
	assert_int(v.pad_occupant(core)).is_equal(h.sp.entity_id(TRAINER))
	assert_float(Sphere.great_circle(v.pos(h.sp.entity_id(1)), v.pos(core))).is_equal_approx(400.0, 2.0 * WorldDefs.build_cell_m())
	assert_int(h.sp.entity_id(MAST)).is_equal(NONE)
	assert_vector(h.w.economy().economy.stockpile(0)).is_equal(Vector2i(1234, 200))   # A-200
	assert_object(h.director()._marks).is_not_null()
	assert_int(h.director()._marks.id_of(&"trainer")).is_equal(h.sp.entity_id(TRAINER))
	assert_int(h.director()._marks.id_of(&"mast")).is_equal(NONE)
	assert_vector(h.director()._marks.dir_of(&"mast")).is_not_equal(Vector3.ZERO)    # a location until it stands
	h.run(2)
	assert_int(h.rt.result()).is_equal(MissionRuntime.Result.RUNNING)
	assert_int(h.registered()).is_equal(1)                                         # the docked Dart


func test_timed_after_and_respawn_entries_come_when_due() -> void:
	var h: Host = _host()
	_run_until_placed(h, MAST)
	assert_int(h.w.tick()).is_equal(2 * HZ + 1)                                    # placed at mission second 2, first stepped on the tick after
	_run_until_placed(h, FLYER)
	assert_int(h.w.tick()).is_equal(3 * HZ + 1)
	assert_int(h.sp.entity_id(TOWER)).is_equal(NONE)
	_run_until_placed(h, TOWER)
	assert_float(h.rt.objective_states()[0].done_at_s).is_equal_approx(4.0, 0.05)
	assert_int(h.w.tick()).is_equal(roundi(h.rt.objective_states()[0].done_at_s * HZ) + HZ + 1)
	assert_int(h.director()._marks.id_of(&"tower")).is_equal(h.sp.entity_id(TOWER))
	h.run(2)
	assert_int(h.registered()).is_equal(3)                                         # two Darts and the tower have their autopilot
	var old: int = h.sp.entity_id(TRAINER)
	h.kill(old)
	h.tick()
	assert_bool(h.w.view().alive(old)).is_false()
	var died: int = h.w.tick()
	_run_until_placed(h, TRAINER, old)
	assert_int(h.w.tick()).is_equal(died + 2 * HZ + 1)
	assert_int(h.director()._marks.id_of(&"trainer")).is_equal(h.sp.entity_id(TRAINER))
	assert_int(h.w.view().pad_occupant(h.sp.entity_id(0))).is_equal(h.sp.entity_id(TRAINER))


func test_a_placed_or_respawned_unit_is_not_produced() -> void:
	var h: Host = _host()
	_run_until_placed(h, FLYER)
	var old: int = h.sp.entity_id(TRAINER)
	h.kill(old)
	_run_until_placed(h, TRAINER, old)
	h.run(3)
	assert_int(h.rt.objective_states()[1].count).is_equal(0)                       # PRODUCE dart
	var yard: int = h.w.spawn_placed(0, h.content.entity_index[&"shipyard"], MissionPlaces.offset(h.w.view().pos(h.sp.entity_id(0)).normalized(), 270.0, 400.0), Vector3.ZERO, 0.0, NONE)
	assert_int(yard).is_not_equal(NONE)
	assert_int(h.w.apply_command(Command.produce(0, yard, h.content.entity_index[&"dart"], 1)).code).is_equal(CommandResult.Code.ACCEPTED)
	for _i: int in 60 * HZ:
		if h.rt.objective_states()[1].count > 0:
			break
		h.tick()
	assert_int(h.rt.objective_states()[1].count).is_equal(1)                       # a really produced Dart counts


func test_a_mid_mission_save_runs_on_byte_identical() -> void:
	var h: Host = _host()
	h.run(80)                                                                      # the mast stands; the flyer and the tower are still to come
	h.kill(h.sp.entity_id(TRAINER))
	h.run(5)                                                                       # and the respawn is counting
	_assert_resumes(h, h.save(), 300)
	assert_int(h.sp.entity_id(TOWER)).is_not_equal(NONE)


func test_a_save_on_the_tick_an_entry_is_placed_keeps_its_autopilot() -> void:
	for entry: int in [FLYER, TOWER]:
		var h: Host = _host()
		_run_until_placed(h, entry)                                                # that tick has just been stepped and drained
		var before: int = h.registered()
		_assert_resumes(h, h.save(), 30)
		assert_int(h.registered()).is_equal(before + 1)


func test_a_save_with_an_entry_due_at_the_next_step() -> void:
	var h: Host = _host()
	h.run(3 * HZ)
	assert_int(h.sp.entity_id(FLYER)).is_equal(NONE)
	var due: Array = h.sp.save_state()["due"]
	assert_int(due[FLYER]).is_equal(1)
	_assert_resumes(h, h.save(), 30)
	assert_int(h.sp.entity_id(FLYER)).is_not_equal(NONE)


func test_a_timed_entry_that_does_not_fit_is_retried() -> void:
	var h: Host = _host({"entities": [
			{"tag": "home_core", "def": "core", "slot": 0, "place": {"slot": 0}},
			{"tag": "first", "def": "dart", "slot": 0, "place": {"dock": "tag:home_core"}},
			{"tag": "second", "def": "dart", "slot": 0, "place": {"dock": "tag:home_core"}, "at_s": 0}]})
	h.tick()
	assert_int(h.sp.entity_id(2)).is_equal(NONE)                                   # the pad is taken
	h.kill(h.sp.entity_id(1))
	_run_until_placed(h, 2, NONE, 5)
	assert_int(h.w.view().pad_occupant(h.sp.entity_id(0))).is_equal(h.sp.entity_id(2))


func test_an_untimed_entry_that_does_not_fit_fails_the_load() -> void:
	var blocked: Host = Host.new(_mission({"entities": [{"tag": "a", "def": "core", "slot": 0, "place": {"slot": 0}},
			{"def": "pad", "slot": 0, "place": {"slot": 0}}]}))
	assert_bool(blocked.start()).is_false()
	assert_str(blocked.sp.last_error).contains("entities[1] (pad)")
	var lost: Host = Host.new(_mission({"entities": [{"tag": "a", "def": "core", "slot": 0, "place": {"slot": 0}},
			{"tag": "b", "place": {"feature": "no_such_feature"}}]}))
	assert_bool(lost.start()).is_false()
	assert_str(lost.sp.last_error).contains("no_such_feature")


func test_a_mission_with_errors_never_runs() -> void:
	var good: Host = _host()
	for patch: Dictionary in [{"rules": {"start_kit": {"core": 1}}}, {"entities": ["x"]}]:
		var bad: MissionDef = _mission(patch)
		assert_array(bad.errors).is_not_empty()
		assert_object(MatchWorldBuilder.build_world(good.setup, good.content, false, bad)).is_null()
		assert_str(MatchWorldBuilder.last_error).is_equal(bad.errors[0])
		var sp: MissionSpawner = MissionSpawner.new(bad, MatchWorldBuilder.map_features(good.setup), good.content, good.w.terrain())
		assert_str(sp.last_error).is_equal(bad.errors[0])
		var live: int = good.w.store().live_count()
		assert_bool(sp.place_start(good.w)).is_false()
		sp.after_tick(good.w, [])
		sp.place_due(good.w)
		assert_int(good.w.store().live_count()).is_equal(live)
		assert_bool(sp.restore(sp.save_state())).is_false()


func test_restore_refuses_a_state_that_is_not_this_mission_s() -> void:
	var h: Host = _host()
	var good: Dictionary = h.sp.save_state()
	for bad: Dictionary in [{}, {"ids": [1], "due": [0], "died": [-1]}, _with(good, "ids", 0, 1.5), _with(good, "due", MAST, 2),
			_with(good, "died", 0, -2), _with(good, "ids", 2, 5), _with(good, "ids", 0, "x")]:
		assert_bool(h.sp.restore(bad)).override_failure_message(str(bad)).is_false()
	assert_dict(h.sp.save_state()).is_equal(good)
	assert_bool(h.sp.restore(good)).is_true()


func test_copy_rules_maps_the_mission_fields() -> void:
	var r: MatchRules = WorldTestKit.rules(5.0, 9.0)
	MissionSpawner.copy_rules(_mission({"rules": {"start_kit": [], "sun_period_s": 2160, "sun_phase_deg": 90, "core_exposure_s": 0,
			"hard_end_s": 2400, "start_ice": 0}}), r)
	assert_float(r.sun_period_s).is_equal(2160.0)
	assert_float(r.sun_phase_deg).is_equal(90.0)
	assert_float(r.cold_trap_sunlit_mult).is_equal(-1.0)
	assert_float(r.core_exposure_s).is_equal(-1.0)                                 # 0 = no timer, as the 02 s16.3 example writes it
	assert_float(r.hard_end_s).is_equal(2400.0)
	assert_int(r.start_ore).is_equal(-1)
	assert_int(r.start_ice).is_equal(0)


func test_copy_rules_maps_the_adjutant() -> void:
	var r: MatchRules = WorldTestKit.rules(5.0, 9.0)
	for row: Array in [[{}, [], &"economy"], [{}, ["economy"], &"economy"],
			[{"adjutant": "off"}, ["economy"], &"off"], [{"adjutant": "economy"}, [], &"economy"], [{"adjutant": "allowed"}, [], &"full"]]:
		var rules: Dictionary = row[0]
		var block: Dictionary = {"rules": rules.merged({"start_kit": []}), "assist_options": row[1]}
		r.adjutant_allowed = &"economy"   # the mode's value: an absent `rules.adjutant` keeps it
		MissionSpawner.copy_rules(_mission(block), r)
		assert_str(String(r.adjutant_allowed)).override_failure_message(str(row)).is_equal(String(row[2] as StringName))


func test_only_the_listed_slots_get_the_kit() -> void:
	var m: MissionDef = _mission({"teams": [[0], [1]], "rules": {"start_kit": [1]}, "entities": [{"tag": "a", "def": "core", "slot": 0, "place": {"slot": 0}}]})
	assert_array(m.errors).is_empty()
	var setup: MatchSetup = MatchSetup.new()
	var _a: MatchSetup = setup.add(MatchSlot.make(0, 0, &"", PlayerTable.KIND_HUMAN)).add(MatchSlot.make(1, 1, &"", PlayerTable.KIND_BOT))
	var w: SimWorld = MatchWorldBuilder.build_world(setup, Ai16Kit.content(), false, m)
	assert_int(w.view().player_state(0).structure_count).is_equal(0)
	assert_int(w.view().player_state(1).structure_count).is_equal(4)


func _with(state: Dictionary, key: String, i: int, v: Variant) -> Dictionary:
	var out: Dictionary = state.duplicate(true)
	var list: Array = out[key]
	list[i] = v
	return out


func _neutral(w: SimWorld) -> int:
	var n: int = 0
	for s: int in w.store().structures:
		n += 1 if w.store().owner[s] >= PlayerTable.SLOTS else 0
	return n
