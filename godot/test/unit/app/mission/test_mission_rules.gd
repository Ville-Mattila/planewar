extends GdUnitTestSuite
## timing: runaway guards only (R0 B.17 A-97)
## APP-03, the review of #361: the rules of the mission host that no other test held: the release, the save block, the
## mission file hash, the panel texts, the offered trainer's keys and the hidden pilot assist.

const DIR: String = "res://test/unit/app/mission/"
const HZ: int = 30

var _content: ContentSet = null
var _made: Array[MatchController] = []


func before_test() -> void:
	MissionCatalog.dir = DIR
	_content = Ai16Kit.content()


func after_test() -> void:
	MissionCatalog.dir = MissionCatalog.DEFAULT_DIR
	for mc: MatchController in _made:
		mc.free()
	_made.clear()
	App.offline_match = false


func _controller() -> MissionMatchController:
	var mc: MissionMatchController = MissionMatchController.new()
	_made.append(mc)
	add_child(mc)
	remove_child(mc)   # ticked by hand
	return mc


func _start(id: StringName = &"m1") -> MissionMatchController:
	var mc: MissionMatchController = _controller()
	mc.mission = MissionSession.open(id)
	var res: Result = mc.start(MissionSetup.build(mc.mission.def), _content, true)
	assert_bool(res.ok).override_failure_message(res.message).is_true()
	return mc


func _load(from: MissionMatchController) -> MissionMatchController:
	var mc: MissionMatchController = _controller()
	var res: Result = mc.load_bytes(from.save_bytes(), _content)
	assert_bool(res.ok).override_failure_message(res.message).is_true()
	return mc


func _run(mc: MatchController, n: int) -> void:
	for _i: int in n:
		mc.tick_once()


func _entity(mc: MissionMatchController, i: int) -> int:
	return mc.mission.spawner.entity_id(i)


func _kill(mc: MatchController, id: int) -> void:
	var _r: CommandResult = mc.world().apply_command(CommandPayload.debug_set(0, id, CommandPayload.SET_KILL, 0.0))
	mc.tick_once()


func test_a_deliberate_release_is_never_followed_by_a_possession() -> void:
	var mc: MissionMatchController = _start()
	_run(mc, 4)
	var first: int = _entity(mc, 1)
	var _r: CommandResult = mc.release()
	_run(mc, 2)
	_kill(mc, first)
	_run(mc, 3 * HZ)
	assert_int(mc.possessed_id).is_equal(0)
	assert_int(mc.mission.offer_id).is_equal(_entity(mc, 1))


func test_the_release_is_in_the_save() -> void:
	var a: MissionMatchController = _start()
	_run(a, 4)
	var _r: CommandResult = a.release()
	_run(a, 2)
	var b: MissionMatchController = _load(a)
	assert_bool(b.mission.released).is_true()
	_kill(b, _entity(b, 1))
	_run(b, 3 * HZ)
	assert_int(b.possessed_id).is_equal(0)


func test_the_sim_winner_is_in_the_save() -> void:
	var a: MissionMatchController = _start(&"m2")
	_run(a, 3)
	_kill(a, _entity(a, 1))
	_run(a, 2)
	assert_int(a.mission.result()).is_equal(MissionRuntime.Result.WON)
	assert_int(_load(a).mission.result()).is_equal(MissionRuntime.Result.WON)


func test_a_changed_mission_file_refuses_its_old_save() -> void:
	var a: MissionMatchController = _start()
	_run(a, 3)
	var s: MatchSave = MatchSave.unpack(a.save_bytes())
	assert_str(str(s.mission["hash"])).is_equal(MissionCatalog.hash_of(&"m1"))
	assert_str(MissionCatalog.hash_of(&"m1")).is_not_equal(MissionCatalog.hash_of(&"m2"))
	s.mission["hash"] = "another file"
	var res: Result = _controller().load_bytes(MatchSave.pack(s.setup, s.tick, s.world_bytes, s.mission), _content)
	assert_bool(res.ok).is_false()


func test_the_pilot_assist_is_hidden_until_wingmen_fly() -> void:
	assert_array(Array(MissionCatalog.assist_options(&"m4"))).is_equal(["economy"])


func test_the_landing_goals_read_differently() -> void:
	var mc: MissionMatchController = _start(&"m4")
	var states: Array[ObjectiveState] = mc.mission.runtime.objective_states()
	var lines: PackedStringArray = PackedStringArray()
	for i: int in range(1, 4):
		var _a: bool = lines.append(MissionText.objective(states[i]))
	assert_str(lines[0]).contains("Home Core")
	assert_str(lines[1]).contains("Survey Pad")
	assert_str(lines[1]).contains("by hand")
	assert_str(lines[2]).contains("Ace")
	assert_bool(lines[0] != lines[1] and lines[1] != lines[2] and lines[0] != lines[2]).is_true()


func test_the_gates_of_the_mission_are_world_points() -> void:
	var mc: MissionMatchController = _start(&"m4")
	var o: ObjectiveState = mc.mission.gate_objective()
	assert_str(String(o.id)).is_equal("o_rings")
	var points: PackedVector3Array = mc.mission.gate_points(o)
	assert_int(points.size()).is_equal(2)
	assert_float(points[0].length()).is_greater(Sphere.PLANET_RADIUS)
	assert_float(points[0].distance_to(points[1])).is_greater(500.0)
	assert_object(_start().mission.gate_objective()).is_null()
