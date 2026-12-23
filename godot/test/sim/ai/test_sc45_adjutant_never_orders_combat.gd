extends GdUnitTestSuite
## SC-45 adjutant_never_orders_combat (05 s11.2; AI-29): a human slot with the Adjutant on for 15 min on cradle, once with
## `adjutant_assist` and once with `adjutant_economy`. The human queues two Darts at the start (never cancelled), builds
## power consumers, and loses its Harvester at 5:00. Both: no ORDER to a combat unit, no CANCEL. Economy: no tower or
## Outpost BUILD, PRODUCE only Harvesters and Haulers, power supply >= demand for >= 90 % of the run.

const HZ: int = Ai29Kit.HZ
const MIN: int = Ai29Kit.MIN
const RUN: int = 15 * MIN
const COMBAT: Array[StringName] = [&"dart", &"lancer", &"bomber", &"scout", &"siege_crawler"]


func _run(profile: int) -> Dictionary:
	var hook: Ai29Kit.Hook = Ai29Kit.Hook.new()
	var w: SimWorld = Ai29Kit.world(hook)
	var yard: int = Ai29Kit.first_of(w, 0, Ai29Kit.def(&"shipyard"))
	w.economy().economy.credit(0, 2000, 1000)
	var on: CommandResult = w.apply_command(Command.set_adjutant(0, true, profile, 7))
	assert_int(on.code).is_equal(CommandResult.Code.ACCEPTED)
	var r: CommandResult = w.apply_command(Command.produce(0, yard, Ai29Kit.def(&"dart"), 2))
	assert_int(r.code).is_equal(CommandResult.Code.ACCEPTED)
	var sim_alerts: int = 0
	var powered: int = 0
	var samples: int = 0
	for t: int in RUN:
		sim_alerts += Ai29Kit.run(w, 1)
		if t % (60 * HZ) == 0:
			w.economy().economy.credit(0, 300, 200)
		if t == 2 * MIN:
			# power consumers the Adjutant has to keep supplied
			var core: Vector3 = w.view().pos(Ai29Kit.first_of(w, 0, Ai29Kit.def(&"core")))
			for k: int in 3:
				var dir: Vector3 = (core + Vector3(220.0 + 40.0 * k, 0.0, 180.0)).normalized()
				var _b: CommandResult = w.apply_command(Command.build(0, Ai29Kit.def(&"autocannon_turret"), Sphere.cell_of(dir, Sphere.GRID_BUILD), 0))
		if t == 5 * MIN:
			var h: int = Ai29Kit.first_of(w, 0, Ai29Kit.def(&"harvester"))
			var _k: CommandResult = w.apply_command(CommandPayload.debug_set(0, h, CommandPayload.SET_KILL, 0.0))
		if t % HZ == 0:
			var pb: Vector2 = w.view().power_balance(0)
			samples += 1
			powered += 1 if pb.x >= pb.y else 0
	var out: Dictionary = {"w": w, "rec": hook.rec, "alerts": sim_alerts, "power01": float(powered) / float(samples)}
	return out


func _check_common(d: Dictionary) -> void:
	var rec: Ai29Kit.Recorder = d["rec"]
	var w: SimWorld = d["w"]
	var accepted_build_produce: int = 0
	for i: int in rec.cmds.size():
		var c: Command = rec.cmds[i]
		if c.kind == Command.Kind.ORDER and (c.payload[1] & OrderSpec.FLAG_PREPEND) != 0:
			continue   # the autopilot's system RETURN (05 s2.4), not the Adjutant
		assert_int(c.kind).is_not_equal(Command.Kind.CANCEL_PRODUCE)
		assert_int(c.kind).is_not_equal(Command.Kind.CANCEL_BUILD)
		assert_int(c.kind).is_not_equal(Command.Kind.TOGGLE_AUTO_REPLENISH)
		assert_int(c.kind).override_failure_message("an ORDER with a skirmish-default toggle set").is_not_equal(Command.Kind.ORDER)
		assert_int(c.player).is_equal(0)
		accepted_build_produce += 1 if rec.codes[i] == CommandResult.Code.ACCEPTED else 0
	assert_int(rec.cmds.size()).override_failure_message("the Adjutant did nothing: the scenario proves nothing").is_greater(0)
	assert_int(int(d["alerts"])).override_failure_message("one ADJUTANT alert per action").is_equal(rec.alerts)
	assert_int(rec.alerts).is_equal(accepted_build_produce)
	assert_int(w.view().player_state(0).adjutant_profile).is_greater_equal(0)


func _names(rec: Ai29Kit.Recorder, kind: int) -> Dictionary:
	var out: Dictionary = {}
	for i: int in rec.cmds.size():
		if rec.cmds[i].kind == kind and rec.codes[i] == CommandResult.Code.ACCEPTED:
			var id: StringName = Ai29Kit.content().entity_index.find_key(Ai29Kit.def_of(rec.cmds[i]))
			out[id] = int(out.get(id, 0)) + 1
	return out


func test_sc45_assist_never_orders_combat_or_cancels() -> void:
	var d: Dictionary = _run(AdjutantParams.ASSIST)
	_check_common(d)
	var rec: Ai29Kit.Recorder = d["rec"]
	print("SC-45 assist: builds %s produces %s power>=1 %.3f alerts %d" % [_names(rec, Command.Kind.BUILD), _names(rec, Command.Kind.PRODUCE), d["power01"], d["alerts"]])


func test_sc45_economy_builds_no_towers_or_outposts_and_keeps_the_power() -> void:
	var d: Dictionary = _run(AdjutantParams.ECONOMY)
	_check_common(d)
	var rec: Ai29Kit.Recorder = d["rec"]
	var builds: Dictionary = _names(rec, Command.Kind.BUILD)
	var produces: Dictionary = _names(rec, Command.Kind.PRODUCE)
	print("SC-45 economy: builds %s produces %s power>=1 %.3f alerts %d" % [builds, produces, d["power01"], d["alerts"]])
	for id: StringName in builds.keys():
		assert_array([&"solar_array", &"reactor", &"refinery"]).contains([id])
	for id: StringName in produces.keys():
		assert_array([&"harvester", &"hauler"]).contains([id])
	for id: StringName in COMBAT:
		assert_bool(produces.has(id)).is_false()
	assert_bool(produces.has(&"harvester")).override_failure_message("the lost Harvester was not replaced").is_true()
	assert_float(float(d["power01"])).is_greater_equal(0.9)
