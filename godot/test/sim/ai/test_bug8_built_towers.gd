extends GdUnitTestSuite
## BUG-8: a tower placed with a BUILD command gets its autopilot when it is finished (BUILD_DONE), aims and hits, on the
## shipped defs and the shipped driver (`Bug8Kit`).
## timing: runaway guards only (R0 B.17 A-97)

const HZ: int = Bug8Kit.HZ
const TOWERS: Array[StringName] = [&"autocannon_turret", &"flak_battery", &"missile_tower", &"rail_lance"]


# The real path for one def: BUILD, assembly, BUILD_DONE, an enemy Dart in range for 30 s.
func _built_tower_hits(id: StringName) -> void:
	var w: SimWorld = Bug8Kit.world()
	var d: AiDriver = Bug8Kit.driver(w)
	var tw: int = Bug8Kit.place(w, id)
	assert_int(tw).override_failure_message("%s: BUILD refused" % id).is_not_equal(0)
	assert_bool(Bug8Kit.finish(w, tw)).override_failure_message("%s: never finished" % id).is_true()
	var foe: int = Bug8Kit.raider(w, tw, 400.0, Bug8Kit.height_in(id))
	var hits: int = Bug8Kit.shoot(w, tw, foe, 30 * HZ)
	assert_bool(w.view().visible_to(0, foe)).is_true()
	assert_int(d.state.cls[EntityId.slot(tw)]).override_failure_message("%s: no autopilot" % id).is_equal(AiClassTable.tower_class(Bug8Kit.content()))
	assert_int(hits).override_failure_message("%s: no hit in 30 s" % id).is_greater(0)
	assert_float(w.store().hp[EntityId.slot(foe)]).is_less(Bug8Kit.TANK_HP)


func test_a_built_autocannon_turret_hits_a_raider() -> void:
	_built_tower_hits(TOWERS[0])


func test_a_built_flak_battery_hits_a_raider() -> void:
	_built_tower_hits(TOWERS[1])


func test_a_built_missile_tower_hits_a_raider() -> void:
	_built_tower_hits(TOWERS[2])


func test_a_built_rail_lance_hits_a_raider() -> void:
	_built_tower_hits(TOWERS[3])


func _tower_cls() -> int:
	return AiClassTable.tower_class(Bug8Kit.content())


func _finished(w: SimWorld, id: StringName, centre: Vector3 = Bug8Kit.C0) -> int:
	var tw: int = Bug8Kit.place(w, id, centre)
	assert_int(tw).override_failure_message("%s: BUILD refused" % id).is_not_equal(0)
	assert_bool(Bug8Kit.finish(w, tw)).override_failure_message("%s: never finished" % id).is_true()
	return tw


# Registered exactly once: not as a site (nor a cancelled one), once at BUILD_DONE, not again after a SPAWN of the same id,
# and gone with its death.
func test_a_tower_is_registered_once_from_completion_to_death() -> void:
	var w: SimWorld = Bug8Kit.world()
	var d: AiDriver = Bug8Kit.driver(w)
	var batch: AiBatch = d._batches[_tower_cls()]
	var _x: Array[SimEvent] = Bug8Kit.step(w)
	var dropped: int = Bug8Kit.place(w, &"flak_battery")
	var _c: int = w.economy().construction.cancel(EntityId.slot(dropped))
	var tw: int = Bug8Kit.place(w, &"autocannon_turret")
	for _k: int in 5 * HZ:
		var _e: Array[SimEvent] = Bug8Kit.step(w)
	assert_bool(w.economy().construction.is_site(EntityId.slot(tw))).is_true()
	assert_int(batch.ids.size()).override_failure_message("a site has an autopilot").is_equal(0)
	assert_bool(Bug8Kit.finish(w, tw)).is_true()
	var _e2: Array[SimEvent] = Bug8Kit.step(w)
	assert_array(Array(batch.ids)).is_equal([tw])
	var n: int = d.state.registered_count()
	var ev: SimEvent = SimEvent.new()
	ev.kind = SimEvent.Kind.SPAWN
	ev.a = tw
	ev.b = w.view().def_id(tw)
	d.on_event(ev)
	assert_array(Array(batch.ids)).is_equal([tw])
	assert_int(d.state.registered_count()).is_equal(n)
	Bug8Kit.destroy(w, tw)
	var _e3: Array[SimEvent] = Bug8Kit.step(w)
	assert_bool(w.view().alive(tw)).is_false()
	assert_int(batch.ids.size()).is_equal(0)
	assert_int(d.state.registered_count()).is_equal(n - 1)


# 02 s5.4: the supply network fills the pool (`ammo_refill_per_s`, free). A finished tower starts empty and is full
# `ammo_pool / ammo_refill_per_s` seconds later; the hit tests above run through that filling.
func test_the_supply_network_fills_a_new_towers_magazine() -> void:
	for id: StringName in TOWERS:
		var w: SimWorld = Bug8Kit.world()
		var _d: AiDriver = Bug8Kit.driver(w)
		var tw: int = _finished(w, id)
		var pool: int = Bug8Kit.pool(id)
		var rate: float = TargetParams.num(Bug8Kit.block(id), "ammo_refill_per_s", 0.0)
		var at_done: int = w.view().ammo(tw)
		assert_int(at_done).override_failure_message("%s starts with %d" % [id, at_done]).is_between(0, 1)
		var full_ticks: int = ceili(float(pool) / rate * float(HZ))
		for _k: int in full_ticks / 2:
			var _e: Array[SimEvent] = Bug8Kit.step(w)
		assert_int(w.view().ammo(tw)).override_failure_message("%s half way" % id).is_between(pool / 2 - 1, pool / 2 + 1)
		for _k: int in full_ticks - full_ticks / 2 + 1:
			var _e: Array[SimEvent] = Bug8Kit.step(w)
		assert_int(w.view().ammo(tw)).override_failure_message("%s full" % id).is_equal(pool)


# 02 s5.4 / s8.4: a power ratio below `tower_offline_ratio` takes a built tower offline; it fires again when power returns.
func test_an_unpowered_built_tower_is_offline_until_power_returns() -> void:
	var w: SimWorld = Bug8Kit.world()
	var d: AiDriver = Bug8Kit.driver(w)
	var tw: int = _finished(w, &"autocannon_turret")
	for s: int in w.view().structures():
		if w.view().team(s) == 0 and w.view().def_id(s) in [Bug8Kit.def(&"reactor"), Bug8Kit.def(&"solar_array")]:
			Bug8Kit.destroy(w, s)
	for _k: int in 3:
		Bug8Kit.stamp(w, &"flak_battery")   # consumers: 20 supplied, 46 wanted
	var foe: int = Bug8Kit.raider(w, tw, 400.0, 150.0)
	var _settle: int = Bug8Kit.shoot(w, tw, foe, HZ)
	assert_float(w.view().stockpile(0).z).is_less(Bug8Kit.content().economy.tower_offline_ratio)
	assert_int(Bug8Kit.shoot(w, tw, foe, 10 * HZ)).is_equal(0)
	assert_int(d.state.mode[EntityId.slot(tw)]).is_equal(AiTag.Tag.OFFLINE)
	Bug8Kit.stamp(w, &"reactor")
	assert_int(Bug8Kit.shoot(w, tw, foe, 10 * HZ)).is_greater(0)


# 02 s5.4: a tower outside the network never refills, so one built by a lone Relay Pylon has an empty pool and stays silent
# (it still tracks); once a root covers it, it fills and fires.
func test_a_built_tower_without_ammunition_is_silent_until_supplied() -> void:
	var w: SimWorld = Bug8Kit.world()
	var d: AiDriver = Bug8Kit.driver(w)
	var far: Vector3 = DartKit.offset(Bug8Kit.C0, 0.0, 3000.0)
	var _p: int = w.economy().build.stamp(0, Bug8Kit.def(&"relay_pylon"), Sphere.cell_of(far, Sphere.GRID_BUILD), 0, true)
	w.economy().economy.mark_dirty()
	for _k: int in HZ:
		var _e: Array[SimEvent] = Bug8Kit.step(w)
	var tw: int = _finished(w, &"autocannon_turret", far)
	var foe: int = Bug8Kit.raider(w, tw, 400.0, 150.0)
	assert_int(Bug8Kit.shoot(w, tw, foe, 10 * HZ)).is_equal(0)
	assert_int(w.economy().supply.unsupplied[EntityId.slot(tw)]).is_equal(1)
	assert_int(w.view().ammo(tw)).is_equal(0)
	assert_int(d.state.target[EntityId.slot(tw)]).is_equal(foe)
	var root: int = Sphere.cell_of(DartKit.offset(far, 0.0, 200.0), Sphere.GRID_BUILD)
	var _o: int = w.economy().build.stamp(0, Bug8Kit.def(&"outpost"), root, 0, true)
	w.economy().economy.mark_dirty()
	assert_int(Bug8Kit.shoot(w, tw, foe, 10 * HZ)).is_greater(0)


# 01 s4.4: possess, the brain lets go of the trigger; release, it aims and hits again.
func test_a_possessed_and_released_built_tower_goes_back_to_autopilot() -> void:
	var w: SimWorld = Bug8Kit.world()
	var d: AiDriver = Bug8Kit.driver(w)
	var tw: int = _finished(w, &"autocannon_turret")
	var foe: int = Bug8Kit.raider(w, tw, 400.0, 150.0)
	assert_int(Bug8Kit.shoot(w, tw, foe, 5 * HZ)).is_greater(0)
	assert_int(w.apply_command(Command.possess(0, tw)).code).is_equal(CommandResult.Code.ACCEPTED)
	var _in_flight: int = Bug8Kit.shoot(w, tw, foe, 2 * HZ)
	assert_int(w.view().control_state(tw)).is_equal(ControlMachine.State.POSSESSED)
	assert_int(Ai17Kit.buttons(w, tw) & PilotInput.FIRE1).is_equal(0)
	assert_int(Bug8Kit.shoot(w, tw, foe, HZ)).is_equal(0)
	assert_int(w.apply_command(Command.release(0)).code).is_equal(CommandResult.Code.ACCEPTED)
	assert_int(Bug8Kit.shoot(w, tw, foe, 5 * HZ)).is_greater(0)
	assert_int(w.view().control_state(tw)).is_not_equal(ControlMachine.State.POSSESSED)
	assert_int(d.state.cls[EntityId.slot(tw)]).is_equal(_tower_cls())


func _restore(bytes: PackedByteArray, d2: AiDriver) -> SimWorld:
	var w2: SimWorld = SimWorld.deserialize(bytes, Bug8Kit.content(), d2)
	assert_object(w2).is_not_null()
	d2.set_terrain(w2.terrain())
	return w2


# Steps both worlds `ticks` times with the raider held; the first compared tick (every 5th and the last) whose bytes differ (-1: none).
func _first_diff(w: SimWorld, w2: SimWorld, foe: int, ticks: int) -> int:
	var p: Vector3 = w.view().pos(foe)
	for k: int in ticks:
		IntelKit.teleport(w, foe, p)
		IntelKit.teleport(w2, foe, p)
		var _a: Array[SimEvent] = Bug8Kit.step(w)
		var _b: Array[SimEvent] = Bug8Kit.step(w2)
		if (k % 5 == 0 or k == ticks - 1) and w.serialize() != w2.serialize():
			return k
	return -1


# S4: saved as a site 5 s before it is done, restored: it finishes, registers and fights in both, byte-identical for 300 ticks.
# Then again from the very tick of BUILD_DONE (the event still waits for the hook, SimEvents.pending).
func test_a_site_that_finishes_after_a_load_runs_on_byte_identical() -> void:
	var w: SimWorld = Bug8Kit.world()
	var d: AiDriver = Bug8Kit.driver(w)
	var tw: int = Bug8Kit.place(w, &"autocannon_turret")
	var foe: int = Bug8Kit.raider(w, tw, 400.0, 150.0)
	var _h: int = Bug8Kit.shoot(w, tw, foe, 15 * HZ)
	assert_bool(w.economy().construction.is_site(EntityId.slot(tw))).is_true()
	var d2: AiDriver = Bug8Kit.driver(w, false)
	var w2: SimWorld = _restore(w.serialize(), d2)
	assert_int(_first_diff(w, w2, foe, 300)).is_equal(-1)
	assert_int(d2.state.cls[EntityId.slot(tw)]).is_equal(_tower_cls())
	assert_int(d2.state.target[EntityId.slot(tw)]).is_equal(foe)
	assert_bool(d2.serialize() == d.serialize()).is_true()
	var tw2: int = _finished(w, &"flak_battery")
	assert_int(d.state.cls[EntityId.slot(tw2)]).is_equal(AiState.NO_CLASS)   # BUILD_DONE of this tick: next step 3
	var d3: AiDriver = Bug8Kit.driver(w, false)
	var w3: SimWorld = _restore(w.serialize(), d3)
	assert_int(_first_diff(w, w3, foe, 30)).is_equal(-1)
	assert_int(d3.state.cls[EntityId.slot(tw2)]).is_equal(_tower_cls())


# Saved, loaded into a fresh world with a fresh driver, a built tower aims and fires (AI-59: no pass over the structures is needed
# after a restore). `lead`: the save is taken this many ticks before BUILD_DONE (0: on its tick, the event still waits for the
# hook; negative: after it, the tower has its autopilot).
func test_a_built_tower_fires_after_a_load_whenever_it_was_saved() -> void:
	for id: StringName in TOWERS:
		for lead: int in [-60, -1, 0, 1, 2]:
			var what: String = "%s saved %d ticks before BUILD_DONE" % [id, lead]
			var w: SimWorld = Bug8Kit.world()
			var _d: AiDriver = Bug8Kit.driver(w)
			var tw: int = Bug8Kit.place(w, id)
			var bytes: Array[PackedByteArray] = []
			var done: int = -1
			for _k: int in 90 * HZ:
				var ended: bool = false
				for e: SimEvent in Bug8Kit.step(w):
					ended = ended or (e.kind == SimEvent.Kind.BUILD_DONE and e.a == tw)
				if done < 0 and lead >= 0:
					bytes.append(w.serialize())
					if bytes.size() > lead + 1:
						bytes.remove_at(0)
				done = 0 if ended else (done + 1 if done >= 0 else -1)
				if done >= maxi(-lead, 0):
					break
			assert_int(done).override_failure_message(what + ": never finished").is_equal(maxi(-lead, 0))
			var d2: AiDriver = Bug8Kit.driver(w, false)
			var w2: SimWorld = _restore(bytes[0] if lead >= 0 else w.serialize(), d2)
			var s: int = EntityId.slot(tw)
			assert_bool((w2.view().flags(tw) & EntityStore.F_BUILDING) != 0).override_failure_message(what).is_equal(lead > 0)
			assert_bool(d2.state.cls[s] == _tower_cls()).override_failure_message(what).is_equal(lead < 0)
			var foe: int = Bug8Kit.raider(w2, tw, 400.0, Bug8Kit.height_in(id))
			assert_int(Bug8Kit.shoot(w2, tw, foe, 30 * HZ)).override_failure_message(what + ": no hit in 30 s").is_greater(0)
			assert_int(d2.state.cls[s]).override_failure_message(what).is_equal(_tower_cls())
			assert_int(d2.state.target[s]).override_failure_message(what).is_equal(foe)


# The Commander bot's own tower: a 1v1 of bots on cradle built the shipped way; the first tower a bot finishes hits a raider.
func test_a_tower_built_by_a_commander_bot_hits_a_raider() -> void:
	var slots: PackedInt32Array = PackedInt32Array([0, 2])
	var w: SimWorld = Ai27Kit.world(8, slots, [&"vanguard"], &"skirmish", PackedInt32Array(), true)
	var d: AiDriver = Ai27Kit.driver(w, slots, 2)
	var tw: int = 0
	for _k: int in 600 * HZ:
		for e: SimEvent in Bug8Kit.step(w):
			if e.kind == SimEvent.Kind.BUILD_DONE and e.team == 0 and AiClassTable.class_of(d._class_table, e.b) == _tower_cls():
				tw = e.a
		if tw != 0:
			break
	assert_int(tw).override_failure_message("the bot finished no tower in 10 min").is_not_equal(0)
	print("BUG-8 first tower of bot 0: tick %d" % w.tick())
	var foe: int = Bug8Kit.raider(w, tw, 350.0, 200.0, 2)
	assert_int(foe).is_not_equal(0)
	assert_int(Bug8Kit.shoot(w, tw, foe, 20 * HZ)).is_greater(0)
	assert_int(d.state.cls[EntityId.slot(tw)]).is_equal(_tower_cls())
