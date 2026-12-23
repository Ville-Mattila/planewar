extends GdUnitTestSuite
## SC-47 save_load_ai_state at "save at 10:00" with the whole AI in the driver (AI-33b): a skirmish on cradle built the
## shipped way (`AiSession.make`): Commander bots (Hard) on slots 0 and 2, a human on slot 1 running the Adjutant
## (`SET_ADJUTANT` assist, all toggles) and a human on slot 3 who drops at 5:00, so the disconnect caretaker runs it from
## 7:00. Saved through `SimWorld.serialize()` at 10:00 and restored into a fresh `AiSession.make` driver (configured as a
## session does, before deserialize). Pass: the driver bytes round-trip; for 300 ticks after the load the restored match
## equals the continuous one every tick in mode / target / aux_id, the Commander and Adjutant bytes and the world bytes.
## The covered Commander / Adjutant state is asserted non-default at the save point. The live governor, economy and military
## sections, the economy cool-downs and the squad floats are also compared directly: bytes compared with bytes cannot see
## what a section drops or rounds.
## timing: runaway guards only (R0 B.17 A-97)

const HZ: int = Ai27Kit.HZ
const BOTS: PackedInt32Array = [0, 2]
const ASSISTED: int = 1
const DROPPED: int = 3
const DROP_TICK: int = 300 * HZ
const SAVE_TICK: int = 600 * HZ
const AFTER_TICKS: int = 300
const SEED: int = 25


## A fresh driver as a session builds it: the two bot teams tracked (the humans' teams are started by their Adjutant).
func _session(w: SimWorld) -> AiDriver:
	return AiSession.make(Ai27Kit.content(), w.terrain(), Ai27Kit.MAP, Rng.new(5), PackedInt32Array([0, 1]))


# The match at 10:00: [world, driver].
func _played() -> Array:
	var slots: PackedInt32Array = PackedInt32Array([0, 2, ASSISTED, DROPPED])
	var w: SimWorld = Ai27Kit.world(SEED, slots, [&"vanguard", &"bulwark"])
	w.add_player(ASSISTED, 2, &"vanguard", PlayerTable.KIND_HUMAN)
	w.add_player(DROPPED, 3, &"vanguard", PlayerTable.KIND_HUMAN)
	var d: AiDriver = Ai27Kit.driver(w, BOTS, BOTS.size())
	var cmd: Command = Command.set_adjutant(ASSISTED, true, AdjutantParams.ASSIST, AdjutantParams.TOGGLES_ALL)
	assert_int(w.apply_command(cmd).code).is_equal(CommandResult.Code.ACCEPTED)
	var _a: int = Ai27Kit.run(w, DROP_TICK)
	w.remove_player(DROPPED)
	w.economy().economy.credit(DROPPED, 2000, 1000)   # as SC-46: the caretaker has something to spend
	var _b: int = Ai27Kit.run(w, SAVE_TICK - w.tick())
	return [w, d]


# The live state of both sides that differs after the load ("" none).
func _live_diff(d: AiDriver, d2: AiDriver) -> String:
	var cb: CommanderBrain = Ai27Kit.commander(d)
	var cb2: CommanderBrain = Ai27Kit.commander(d2)
	var a: Adjutant = d.adjutant()
	var a2: Adjutant = d2.adjutant()
	if cb.governor.serialize() != cb2.governor.serialize():
		return "Commander governor"
	if cb.economy.serialize() != cb2.economy.serialize() or cb.economy._cool != cb2.economy._cool:
		return "Commander economy"
	if cb.military.serialize() != cb2.military.serialize():
		return "Commander military"
	if a.governor.serialize() != a2.governor.serialize():
		return "Adjutant governor"
	if a.economy.serialize() != a2.economy.serialize() or a.economy._cool != a2.economy._cool:
		return "Adjutant economy"
	if a.military.serialize() != a2.military.serialize():
		return "Adjutant military"
	for slot: int in PlayerTable.SLOTS:
		var q: Array[Squad] = cb.military.squads_of(slot)
		var q2: Array[Squad] = cb2.military.squads_of(slot)
		if q.size() != q2.size():
			return "squad count of slot %d" % slot
		for i: int in q.size():
			if q[i].plan_risk != q2[i].plan_risk or q[i].value0 != q2[i].value0 or q[i].lost != q2[i].lost:
				return "squad floats of slot %d" % slot
	return ""


# A live rule cool-down in both economies: none happens to be running at the save tick, so one is planted.
func _plant_cooldowns(w: SimWorld, d: AiDriver) -> void:
	var until: int = w.tick() + AFTER_TICKS
	Ai27Kit.commander(d).economy._cool[BOTS[0] * EconomyManager.N_COOL + EconomyManager.COOL_PADS] = until
	d.adjutant().economy._cool[ASSISTED * EconomyManager.N_COOL + EconomyManager.COOL_PADS] = until


# Every Commander and Adjutant section the bytes carry differs from a fresh session's, so none is compared as empty.
func _assert_state_at_save(w: SimWorld, d: AiDriver) -> void:
	var fresh: AiDriver = _session(w)
	var cb: CommanderBrain = Ai27Kit.commander(d)
	var cf: CommanderBrain = Ai27Kit.commander(fresh)
	for slot: int in BOTS:
		var run: BookRun = cb.run_of(slot)
		assert_bool(run != null and run.done and run.cursor > 0).override_failure_message("slot %d: book not handed over" % slot).is_true()
	assert_int(Ai27Kit.military(d).squads_of(BOTS[0]).size() + Ai27Kit.military(d).squads_of(BOTS[1]).size()) \
			.override_failure_message("no squad at the save").is_greater(0)
	assert_bool(cb.military.serialize() != cf.military.serialize()).override_failure_message("Commander military default").is_true()
	assert_bool(cb.economy.serialize() != cf.economy.serialize()).override_failure_message("Commander economy default").is_true()
	assert_bool(cb.governor.serialize() != cf.governor.serialize()).override_failure_message("Commander governor default").is_true()
	var adj: Adjutant = d.adjutant()
	var af: Adjutant = fresh.adjutant()
	assert_int(adj.profile_of(ASSISTED)).is_equal(AdjutantParams.ASSIST)
	assert_bool(adj.caretaker(DROPPED)).override_failure_message("the caretaker is not running").is_true()
	assert_int(adj.st_thinks).is_greater(0)
	assert_bool(adj.economy.serialize() != af.economy.serialize()).override_failure_message("Adjutant economy default").is_true()
	assert_bool(adj.military.serialize() != af.military.serialize()).override_failure_message("Adjutant military default").is_true()
	assert_bool(adj.governor.serialize() != af.governor.serialize()).override_failure_message("Adjutant governor default").is_true()
	var held: Vector2i = Vector2i.ZERO   # slots with a target, with an aux_id
	for s: int in d.state.cls.size():
		if d.state.cls[s] != AiState.NO_CLASS:
			held += Vector2i(1 if d.state.target[s] != 0 else 0, 1 if d.state.aux_id[s] != 0 else 0)
	assert_int(held.x).override_failure_message("no unit holds a target").is_greater(0)
	assert_int(held.y).override_failure_message("no unit holds an aux_id").is_greater(0)


func test_sc47_skirmish_at_ten_minutes_with_commander_and_adjutant() -> void:
	var r: Array = _played()
	var w: SimWorld = r[0]
	var d: AiDriver = r[1]
	_assert_state_at_save(w, d)
	_plant_cooldowns(w, d)
	var bytes: PackedByteArray = w.serialize()
	var d2: AiDriver = _session(w)
	var w2: SimWorld = SimWorld.deserialize(bytes, Ai27Kit.content(), d2)
	assert_object(w2).override_failure_message("restore refused").is_not_null()
	d2.set_terrain(w2.terrain())
	assert_bool(d2.serialize() == d.serialize()).override_failure_message("driver bytes do not round-trip").is_true()
	assert_bool(w2.serialize() == bytes).is_true()
	var cb: CommanderBrain = Ai27Kit.commander(d)
	var cb2: CommanderBrain = Ai27Kit.commander(d2)
	assert_str(_live_diff(d, d2)).override_failure_message("after the load: " + _live_diff(d, d2)).is_empty()
	var thinks: Vector2i = Vector2i(cb.st_thinks, d.adjutant().st_thinks)
	for k: int in AFTER_TICKS:
		var _x: int = Ai27Kit.run(w, 1)
		var _y: int = Ai27Kit.run(w2, 1)
		var diff: String = _live_diff(d, d2)
		if diff != "":
			pass
		elif d.state.mode != d2.state.mode or d.state.target != d2.state.target or d.state.aux_id != d2.state.aux_id:
			diff = "mode / target / aux_id"
		elif cb.serialize() != cb2.serialize():
			diff = "Commander state"
		elif d.adjutant().serialize() != d2.adjutant().serialize():
			diff = "Adjutant state"
		elif w.serialize() != w2.serialize():
			diff = "world bytes"
		assert_str(diff).override_failure_message("diverges at +%d: %s" % [k, diff]).is_empty()
		if diff != "":
			return
	assert_bool(d2.serialize() == d.serialize()).is_true()
	assert_int(cb2.st_thinks).is_greater(0)                  # both ran after the load, not only their restored bytes
	assert_int(cb.st_thinks).is_greater(thinks.x)
	assert_int(d.adjutant().st_thinks).is_greater(thinks.y)
	assert_int(d2.adjutant().st_thinks).is_greater(0)
