extends GdUnitTestSuite
## AI-29 (05 s8, s9): `Adjutant` in a world: `AiDriver.set_adjutant` (the campaign assist mode), replenishment and the
## player's own auto-replenish target, the reserves, the caretaker's GUARD, the feed alert and the S4 bytes.

const HZ: int = Ai29Kit.HZ
const ALL: int = AdjutantParams.TOGGLES_ALL

var _errors: Array[String] = []


func _sink(_level: int, _tag: StringName, msg: String) -> void:
	_errors.append(msg)


func before_test() -> void:
	_errors.clear()
	Log.set_sink(_sink)


func after_test() -> void:
	Log.set_sink(Callable())


func _produced(rec: Ai29Kit.Recorder, id: StringName) -> int:
	var n: int = 0
	for i: int in rec.cmds.size():
		if rec.cmds[i].kind == Command.Kind.PRODUCE and rec.codes[i] == CommandResult.Code.ACCEPTED \
				and Ai29Kit.def_of(rec.cmds[i]) == Ai29Kit.def(id):
			n += 1
	return n


func test_set_adjutant_refuses_an_unknown_profile_or_slot() -> void:
	var hook: Ai29Kit.Hook = Ai29Kit.Hook.new()
	var _w: SimWorld = Ai29Kit.world(hook)
	hook.driver.set_adjutant(0, &"normal", true, ALL)
	hook.driver.set_adjutant(PlayerTable.SLOTS, &"adjutant_assist", true, ALL)
	assert_int(_errors.size()).is_equal(2)


func test_campaign_assist_runs_without_a_command_and_announces_what_it_does() -> void:
	var hook: Ai29Kit.Hook = Ai29Kit.Hook.new()
	var w: SimWorld = Ai29Kit.world(hook)
	hook.driver.set_adjutant(0, &"adjutant_assist", true, ALL)
	var alerts: int = Ai29Kit.run(w, 20 * HZ)
	var adj: Adjutant = hook.driver.adjutant()
	assert_int(adj.profile_of(0)).is_equal(AdjutantParams.ASSIST)
	assert_int(adj.profile_of(2)).is_equal(-1)
	assert_int(_produced(hook.rec, &"harvester")).is_greater(0)
	assert_int(alerts).is_equal(hook.rec.alerts)
	assert_int(alerts).is_greater(0)
	hook.driver.set_adjutant(0, &"adjutant_assist", false, ALL)
	var _a: int = Ai29Kit.run(w, HZ)
	assert_int(adj.profile_of(0)).is_equal(-1)


func test_a_players_later_set_adjutant_replaces_the_system_profile() -> void:
	var hook: Ai29Kit.Hook = Ai29Kit.Hook.new()
	var w: SimWorld = Ai29Kit.world(hook)
	hook.driver.set_adjutant(0, &"adjutant_assist", true, ALL)
	var _a: CommandResult = w.apply_command(Command.set_adjutant(0, true, AdjutantParams.ECONOMY, 3))
	var _b: int = Ai29Kit.run(w, HZ)
	assert_int(hook.driver.adjutant().profile_of(0)).is_equal(AdjutantParams.ECONOMY)


func test_the_reserves_are_never_spent() -> void:
	var hook: Ai29Kit.Hook = Ai29Kit.Hook.new()
	var w: SimWorld = Ai29Kit.world(hook)
	hook.driver.adjutant().prm.ore_reserve = PackedInt32Array([100000, 100000, 100000])
	hook.driver.set_adjutant(0, &"adjutant_assist", true, ALL)
	var _a: int = Ai29Kit.run(w, 20 * HZ)
	assert_int(_produced(hook.rec, &"harvester")).is_equal(0)


func test_the_players_own_auto_replenish_target_is_left_to_the_sim() -> void:
	var hook: Ai29Kit.Hook = Ai29Kit.Hook.new()
	var w: SimWorld = Ai29Kit.world(hook)
	var bay: int = Ai29Kit.first_of(w, 0, Ai29Kit.def(&"vehicle_bay"))
	var roster: PackedInt32Array = PackedInt32Array([Ai29Kit.def(&"harvester"), 2])
	var _a: CommandResult = w.apply_command(Command.toggle_auto_replenish(0, bay, true, roster))
	hook.driver.set_adjutant(0, &"adjutant_assist", true, ALL)
	var _b: int = Ai29Kit.run(w, 20 * HZ)
	assert_int(_produced(hook.rec, &"harvester")).is_equal(0)
	assert_int(w.view().auto_replenish_target(0, Ai29Kit.def(&"harvester"))).is_equal(2)


func test_the_economy_toggle_off_and_replenish_only_replaces_a_lost_harvester() -> void:
	var hook: Ai29Kit.Hook = Ai29Kit.Hook.new()
	var w: SimWorld = Ai29Kit.world(hook)
	hook.driver.set_adjutant(0, &"adjutant_economy", true, AdjutantParams.TOGGLE_REPLENISH)
	var _a: int = Ai29Kit.run(w, 10 * HZ)
	assert_int(_produced(hook.rec, &"harvester")).is_equal(0)
	var h: int = Ai29Kit.first_of(w, 0, Ai29Kit.def(&"harvester"))
	var _k: CommandResult = w.apply_command(CommandPayload.debug_set(0, h, CommandPayload.SET_KILL, 0.0))
	var _b: int = Ai29Kit.run(w, 10 * HZ)
	assert_int(_produced(hook.rec, &"harvester")).is_equal(1)


func test_the_caretaker_guards_the_threatened_structure() -> void:
	var hook: Ai29Kit.Hook = Ai29Kit.Hook.new()
	var w: SimWorld = Ai29Kit.world(hook)
	var core: int = Ai29Kit.first_of(w, 0, Ai29Kit.def(&"core"))
	var at: Vector3 = w.view().pos(core)
	var up: Vector3 = at.normalized()
	var side: Vector3 = up.cross(Vector3.UP).normalized()
	for k: int in 2:
		var _own: CommandResult = w.apply_command(CommandPayload.debug_spawn(0, Ai29Kit.def(&"dart"), 0, 0,
				at + up * 250.0 + side * (60.0 * k), side * 60.0, side))
	for k: int in 10:
		var _foe: CommandResult = w.apply_command(CommandPayload.debug_spawn(0, Ai29Kit.def(&"dart"), 2, 1,
				at + up * (150.0 + 20.0 * k) - side * (150.0 + 30.0 * k), side * 60.0, side))
	hook.driver.set_adjutant(0, &"adjutant_caretaker", true, 0)
	var guards: int = 0
	for _i: int in 40:
		var _a: int = Ai29Kit.run(w, HZ)
		for c: Command in hook.rec.cmds:
			if c.kind == Command.Kind.ORDER and c.payload[0] == OrderSpec.Kind.GUARD and (c.payload[1] & OrderSpec.FLAG_PREPEND) == 0:
				guards += 1
		if guards > 0:
			break
	assert_int(guards).override_failure_message("no GUARD on a structure under attack").is_greater(0)


func test_the_caretaker_keeps_the_owners_standing_orders() -> void:
	var hook: Ai29Kit.Hook = Ai29Kit.Hook.new()
	var w: SimWorld = Ai29Kit.world(hook)
	var at: Vector3 = w.view().pos(Ai29Kit.first_of(w, 0, Ai29Kit.def(&"core")))
	var up: Vector3 = at.normalized()
	var side: Vector3 = up.cross(Vector3.UP).normalized()
	for k: int in 2:
		var _own: CommandResult = w.apply_command(CommandPayload.debug_spawn(0, Ai29Kit.def(&"dart"), 0, 0,
				at + up * 250.0 + side * (60.0 * k), side * 60.0, side))
	var _a: int = Ai29Kit.run(w, 2)
	var ids: PackedInt32Array = PackedInt32Array()
	for s: int in w.store().ships:
		if w.store().owner[s] == 0:
			var _b: bool = ids.push_back(w.store().id_of(s))
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.MOVE)
	spec.point = at + up * 200.0 + side * 2000.0
	assert_int(w.apply_command(Command.order(0, ids, spec)).code).is_equal(CommandResult.Code.ACCEPTED)
	for k: int in 10:
		var _foe: CommandResult = w.apply_command(CommandPayload.debug_spawn(0, Ai29Kit.def(&"dart"), 2, 1,
				at + up * (150.0 + 20.0 * k) - side * (150.0 + 30.0 * k), side * 60.0, side))
	hook.driver.set_adjutant(0, &"adjutant_caretaker", true, 0)
	var _c: int = Ai29Kit.run(w, 15 * HZ)
	for c: Command in hook.rec.cmds:
		assert_bool(c.kind == Command.Kind.ORDER and c.payload[0] == OrderSpec.Kind.GUARD and (c.payload[1] & OrderSpec.FLAG_PREPEND) == 0).is_false()


func test_the_driver_bytes_round_trip_with_an_adjutant() -> void:
	var hook: Ai29Kit.Hook = Ai29Kit.Hook.new()
	var w: SimWorld = Ai29Kit.world(hook)
	hook.driver.set_adjutant(0, &"adjutant_assist", true, ALL)
	var _a: int = Ai29Kit.run(w, 30 * HZ)
	var bytes: PackedByteArray = hook.driver.serialize()
	var other: AiDriver = Ai29Kit.driver(w)
	assert_bool(other.deserialize(bytes)).is_true()
	assert_array(other.serialize()).is_equal(bytes)
	assert_int(other.adjutant().profile_of(0)).is_equal(AdjutantParams.ASSIST)


func test_a_driver_without_an_adjutant_slot_writes_no_adjutant_section() -> void:
	var hook: Ai29Kit.Hook = Ai29Kit.Hook.new()
	var w: SimWorld = Ai29Kit.world(hook)
	var _a: int = Ai29Kit.run(w, HZ)
	assert_array(hook.driver.adjutant().serialize()).is_empty()


func test_the_sim_sink_emits_an_adjutant_alert_and_the_base_does_nothing() -> void:
	var events: SimEvents = SimEvents.new()
	var sink: SimSink = SimSink.new(null, null, null)
	sink.events = events
	var wrap: CommandSink = CommandSink.new()
	wrap.bind(sink)
	wrap.adjutant_alert(1, 3, 42, Vector3.BACK)
	var out: Array[SimEvent] = events.drain()
	assert_int(out.size()).is_equal(1)
	assert_int(out[0].kind).is_equal(SimEvent.Kind.ALERT)
	assert_int(out[0].a).is_equal(AlertKind.Kind.ADJUTANT)
	assert_int(out[0].b).is_equal(42)
	assert_int(out[0].team).is_equal(1)
	assert_int(out[0].extra[0]).is_equal(3)
	CommandSinkBase.new().adjutant_alert(0, 0, 0, Vector3.ZERO)
	CommandSink.new().adjutant_alert(0, 0, 0, Vector3.ZERO)
