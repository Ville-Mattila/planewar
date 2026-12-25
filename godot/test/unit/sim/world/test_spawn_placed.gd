extends GdUnitTestSuite
## GD-64 (R0 B.41 A-196, A-200): `SimWorld.spawn_placed` per def class, docked and refused placements, S4 after a placement
## before step 1 and between steps, and `MatchRules.start_ore` / `start_ice`. Flat datum unless a map is named.

const K := preload("res://test/unit/sim/economy_test_kit.gd")
const NONE: int = EntityId.NULL_ID
const SITE: Vector3 = Vector3(0.0, 0.0, -1.0)   # far from the kit; a pole, so the direction below is used for bearings
const EAST_SITE: Vector3 = Vector3(0.8, -0.6, 0.0)


func _slot(id: int) -> int:
	return EntityId.slot(id)


func _place(w: SimWorld, id: StringName, at: Vector3, facing: Vector3 = Vector3.ZERO, alt_m: float = 0.0, dock: int = NONE, slot: int = 0) -> int:
	return w.spawn_placed(slot, K.def(id), at, facing, alt_m, dock)


func _spawns(ev: Array[SimEvent]) -> Array[SimEvent]:
	return ev.filter(func(e: SimEvent) -> bool: return e.kind == SimEvent.Kind.SPAWN)


func test_a_structure_is_stamped_finished_with_footprint_and_power() -> void:
	var w: SimWorld = K.solo_world(false)
	var st: EntityStore = w.store()
	var ore: int = K.ore(w)
	var id: int = _place(w, &"reactor", EAST_SITE, Vector3.UP)
	assert_int(id).is_not_equal(NONE)
	var s: int = _slot(id)
	assert_int(st.kind[s]).is_equal(EntityStore.K_STRUCTURE)
	assert_int(st.flags[s] & EntityStore.F_BUILDING).is_equal(0)
	assert_int(st.owner[s]).is_equal(0)
	assert_float(st.hp[s]).is_equal(float(WorldTestKit.content().structures[K.def(&"reactor") - DefRanges.STRUCTURE_BASE].hp))
	assert_float(Sphere.great_circle(st.pos[s], EAST_SITE)).is_less(2.0 * WorldDefs.build_cell_m())
	assert_float(st.fwd[s].dot(st.up[s])).is_equal_approx(0.0, 0.0001)
	assert_float(st.fwd[s].dot(Vector3(0.6, 0.8, 0.0))).is_greater(0.99)           # Vector3.UP projected on the site's tangent plane
	for c: int in w.economy().build.footprint_cells(st.def_id[s], st.anchor_cell[s], 0):
		assert_int(w.economy().build.grid.flags_of(c) & BuildGrid.OCCUPIED).is_not_equal(0)
	var ev: Array[SimEvent] = K.run(w, 1)
	assert_int(_spawns(ev).size()).is_equal(1)
	assert_int(_spawns(ev)[0].a).is_equal(id)
	assert_int(_spawns(ev)[0].b).is_equal(K.def(&"reactor"))
	assert_int(_spawns(ev)[0].tick).is_equal(0)                                    # the tick() of the call, not of the step that drained it
	assert_int(K.count_kind(ev, SimEvent.Kind.BUILD_DONE)).is_equal(0)
	assert_int(K.ore(w)).is_equal(ore)                                             # free
	assert_float(TeamStats.power_balance(st, WorldDefs.new(WorldTestKit.content()), 0).x).is_greater(0.0)


func test_a_tower_carries_its_rounds_and_can_be_possessed() -> void:
	var w: SimWorld = K.solo_world(false)
	var id: int = _place(w, &"flak_battery", EAST_SITE, Vector3.BACK)
	var s: int = _slot(id)
	var pool: int = roundi(Def.num(WorldTestKit.content().structures[K.def(&"flak_battery") - DefRanges.STRUCTURE_BASE].tower["ammo_pool"]))
	assert_int(w.store().ammo[s]).is_equal(pool)
	assert_float(w.store().fwd[s].dot(Vector3.BACK)).is_greater(0.99)
	assert_int(K.code(w, Command.possess(0, id))).is_equal(CommandResult.Code.ACCEPTED)
	var _e: Array[SimEvent] = K.run(w, 1)
	assert_int(w.view().possessor(id)).is_equal(0)


func test_a_built_tower_and_the_kit_shipyard_can_be_possessed() -> void:   # `Build.stamp` is the one path of all three
	var w: SimWorld = K.solo_world()
	assert_int(w.store().flags[K.find(w, &"shipyard")] & EntityStore.F_POSSESSABLE).is_equal(EntityStore.F_POSSESSABLE)
	assert_int(w.store().flags[K.find(w, &"refinery")] & EntityStore.F_POSSESSABLE).is_equal(0)
	assert_int(K.code(w, Command.build(0, K.def(&"autocannon_turret"), K.cell_west(150.0), 0))).is_equal(CommandResult.Code.ACCEPTED)
	var _e: Array[SimEvent] = K.run(w, 1)
	var site: int = w.store().id_of(K.find(w, &"autocannon_turret"))
	assert_int(K.code(w, Command.possess(0, site))).is_equal(CommandResult.Code.REJECTED_NOT_POSSESSABLE)   # still a site
	var done: bool = false
	for _i: int in 90 * 30:
		if K.count_kind(K.run(w, 1), SimEvent.Kind.BUILD_DONE) > 0:
			done = true
			break
	assert_bool(done).is_true()
	assert_int(K.code(w, Command.possess(0, site))).is_equal(CommandResult.Code.ACCEPTED)


func test_a_ground_unit_stands_on_the_terrain() -> void:
	var w: SimWorld = WorldTestKit.world(7, null, &"cradle")
	var at: Vector3 = Vector3(0.923879533, 0.382683432, 0.0)
	var id: int = _place(w, &"harvester", at, Vector3.ZERO)
	var s: int = _slot(id)
	assert_int(w.store().kind[s]).is_equal(EntityStore.K_GROUND)
	assert_vector(w.store().pos[s]).is_equal_approx(w.terrain().surface_point(at), Vector3.ONE * 0.01)
	assert_vector(w.store().vel[s]).is_equal(Vector3.ZERO)
	assert_float(w.store().fwd[s].dot(Vector3.BACK)).is_greater(0.99)              # zero facing = local north


func test_a_ship_flies_above_the_terrain_at_cruise() -> void:
	var w: SimWorld = WorldTestKit.world(7, null, &"cradle")
	var at: Vector3 = Vector3(0.612372436, 0.612372436, 0.5)                       # a crater: the terrain height matters
	var id: int = _place(w, &"dart", at, Vector3.BACK, 300.0, NONE, 1)
	var s: int = _slot(id)
	var h: float = w.terrain().height_at(at.normalized())
	assert_float(Sphere.altitude(w.store().pos[s])).is_equal_approx(h + 300.0, 0.01)
	var def: ShipDef = WorldTestKit.content().ships[K.def(&"dart")]
	assert_float(w.store().vel[s].length()).is_greater(def.v_cruise + 1.0)         # slot 1 is Vanguard: the doctrine's cruise speed
	var plain: int = _place(w, &"dart", at, Vector3.BACK, 600.0)
	assert_float(w.store().vel[_slot(plain)].length()).is_equal_approx(def.v_cruise, 0.01)
	assert_float(w.store().vel[s].normalized().dot(w.store().fwd[s])).is_greater(0.9999)
	assert_int(w.store().flags[s] & EntityStore.F_DOCKED).is_equal(0)
	assert_int(w.store().team[s]).is_equal(1)
	assert_float(w.store().fuel[s]).is_equal(def.fuel_s)
	assert_int(w.store().ammo[s]).is_greater(0)


func test_a_docked_dart_is_possessed_and_launched() -> void:
	var w: SimWorld = K.solo_world(false)
	var core: int = _place(w, &"core", EAST_SITE)
	var id: int = _place(w, &"dart", Vector3.ZERO, Vector3.ZERO, 0.0, core)
	assert_int(id).is_not_equal(NONE)
	var s: int = _slot(id)
	var n: Vector3 = w.store().up[_slot(core)]
	assert_int(w.store().flags[s] & EntityStore.F_DOCKED).is_equal(EntityStore.F_DOCKED)
	assert_int(w.store().flags[s] & EntityStore.F_LANDED).is_equal(EntityStore.F_LANDED)   # a service pad: as `Touchdown` leaves it
	assert_int(w.store().link[s]).is_equal(core)
	assert_float(w.store().fwd[s].dot(n)).is_equal_approx(1.0, 0.0001)             # tail-down
	assert_int(w.view().pad_occupant(core)).is_equal(id)
	assert_int(K.code(w, Command.possess(0, id))).is_equal(CommandResult.Code.ACCEPTED)
	var ev: Array[SimEvent] = K.run(w, 60)
	assert_int(K.count_kind(ev, SimEvent.Kind.LAUNCHED)).is_equal(0)               # it stands until the pilot thrusts
	assert_int(K.count_kind(ev, SimEvent.Kind.DOCKED)).is_equal(0)
	assert_int(w.view().possessor(id)).is_equal(0)
	var pilot: PilotInput = PilotInput.new()
	pilot.thrust = 1.0
	ev.clear()
	for _i: int in 90:
		var _r: CommandResult = w.apply_command(Command.pilot(0, w.tick() + 1, pilot))
		ev.append_array(K.run(w, 1))
	assert_int(K.count_kind(ev, SimEvent.Kind.LAUNCHED)).is_equal(1)
	assert_int(w.store().flags[s] & EntityStore.F_DOCKED).is_equal(0)
	assert_float(Sphere.altitude(w.store().pos[s])).is_greater(20.0)
	assert_float(w.view().hp01(id)).is_equal(1.0)
	assert_int(_place(w, &"dart", Vector3.ZERO, Vector3.ZERO, 0.0, core)).is_not_equal(NONE)   # the pad is free again


func test_a_docked_ship_stays_on_a_shipyard_launch_pad() -> void:
	var w: SimWorld = K.solo_world()
	var yard: int = w.store().id_of(K.find(w, &"shipyard"))
	var id: int = _place(w, &"dart", Vector3.ZERO, Vector3.ZERO, 0.0, yard)
	assert_int(id).is_not_equal(NONE)
	assert_int(K.count_kind(K.run(w, 30), SimEvent.Kind.LAUNCHED)).is_equal(0)     # not enrolled in LaunchBay
	assert_int(w.store().link[_slot(id)]).is_equal(yard)
	assert_int(w.store().flags[_slot(id)] & EntityStore.F_LANDED).is_equal(0)      # a launch pad: DOCKED only


func test_a_pad_that_is_not_free_refuses() -> void:
	var w: SimWorld = K.solo_world()
	var core: int = w.store().id_of(K.find(w, &"core"))
	var refinery: int = w.store().id_of(K.find(w, &"refinery"))
	var first: int = _place(w, &"dart", Vector3.ZERO, Vector3.ZERO, 0.0, core)
	assert_int(first).is_not_equal(NONE)
	var live: int = w.store().live_count()
	assert_int(_place(w, &"dart", Vector3.ZERO, Vector3.ZERO, 0.0, core)).is_equal(NONE)            # taken
	assert_int(_place(w, &"dart", Vector3.ZERO, Vector3.ZERO, 0.0, refinery)).is_equal(NONE)        # no pad
	assert_int(_place(w, &"dart", Vector3.ZERO, Vector3.ZERO, 0.0, first)).is_equal(NONE)           # a ship
	assert_int(_place(w, &"dart", Vector3.ZERO, Vector3.ZERO, 0.0, 0x7FFFFFF)).is_equal(NONE)       # nothing there
	assert_int(_place(w, &"harvester", SITE, Vector3.ZERO, 0.0, core)).is_equal(NONE)               # not a ship
	assert_int(w.store().live_count()).is_equal(live)


func test_a_free_enemy_pad_refuses() -> void:
	var w: SimWorld = WorldTestKit.world()                                         # slots 0 and 1 on two teams
	var core: int = _place(w, &"core", EAST_SITE, Vector3.ZERO, 0.0, NONE, 1)
	assert_int(_place(w, &"dart", Vector3.ZERO, Vector3.ZERO, 0.0, core, 0)).is_equal(NONE)
	assert_int(_place(w, &"dart", Vector3.ZERO, Vector3.ZERO, 0.0, core, 1)).is_not_equal(NONE)     # its owner may


func test_a_pad_a_ship_is_queued_for_refuses() -> void:
	var w: SimWorld = K.solo_world(false)
	var core: int = _place(w, &"core", EAST_SITE)
	var waiting: int = _place(w, &"dart", EAST_SITE, Vector3.ZERO, 300.0)
	var queue: PadQueue = w.economy().docking.queue
	queue.update(PackedInt32Array([waiting]), PackedInt32Array([core]), 1)
	assert_int(_place(w, &"dart", Vector3.ZERO, Vector3.ZERO, 0.0, core)).is_equal(NONE)
	queue.remove(waiting)
	assert_int(_place(w, &"dart", Vector3.ZERO, Vector3.ZERO, 0.0, core)).is_not_equal(NONE)


func test_a_pad_still_being_built_refuses() -> void:
	var w: SimWorld = K.solo_world(false)
	var pad: int = w.economy().build.stamp(0, K.def(&"pad"), Sphere.cell_of(EAST_SITE, Sphere.GRID_BUILD), 0, false)
	assert_int(_place(w, &"dart", Vector3.ZERO, Vector3.ZERO, 0.0, pad)).is_equal(NONE)
	w.store().flags[_slot(pad)] &= ~EntityStore.F_BUILDING
	assert_int(_place(w, &"dart", Vector3.ZERO, Vector3.ZERO, 0.0, pad)).is_not_equal(NONE)


func test_refused_placements_change_nothing() -> void:
	var w: SimWorld = K.solo_world()
	var before: PackedByteArray = w.serialize()
	var core_pos: Vector3 = w.store().pos[K.find(w, &"core")]
	assert_int(_place(w, &"solar_array", core_pos)).is_equal(NONE)                 # blocked footprint
	assert_int(w.spawn_placed(0, -1, SITE, Vector3.ZERO, 0.0, NONE)).is_equal(NONE)
	assert_int(w.spawn_placed(0, DefRanges.WEAPON_BASE, SITE, Vector3.ZERO, 0.0, NONE)).is_equal(NONE)
	assert_int(_place(w, &"dart", SITE, Vector3.ZERO, 300.0, NONE, 5)).is_equal(NONE)      # inactive slot
	assert_int(_place(w, &"dart", SITE, Vector3.ZERO, 300.0, NONE, -1)).is_equal(NONE)
	assert_int(_place(w, &"dart", SITE)).is_equal(NONE)                            # neither altitude nor dock
	assert_int(_place(w, &"dart", Vector3.ZERO, Vector3.ZERO, 300.0)).is_equal(NONE)
	assert_bool(w.serialize() == before).is_true()
	assert_int(_spawns(w.drain_events()).size()).is_equal(1)                       # the kit's Harvester only
	var bare: SimWorld = SimWorld.new(WorldTestKit.content())
	assert_int(_place(bare, &"dart", SITE, Vector3.ZERO, 300.0)).is_equal(NONE)    # before load_map


func test_a_full_store_refuses() -> void:
	var w: SimWorld = K.solo_world(false)
	while w.store().free_count(EntityStore.RANGE_MAIN) > 0:
		var _i: int = w.store().alloc(EntityStore.K_GROUND, 0)
	assert_int(_place(w, &"reactor", EAST_SITE)).is_equal(NONE)
	assert_int(_place(w, &"dart", EAST_SITE, Vector3.ZERO, 100.0)).is_equal(NONE)


func test_caps_count_a_placed_unit_but_do_not_refuse_it() -> void:
	var r: MatchRules = WorldTestKit.rules()
	r.caps.units = 1
	r.caps.structures = 1
	var w: SimWorld = K.solo_world(false, 7, r)
	assert_int(_place(w, &"core", EAST_SITE)).is_not_equal(NONE)
	assert_int(_place(w, &"reactor", Vector3(0.8, -0.59, 0.1))).is_not_equal(NONE)
	for k: int in 3:
		assert_int(_place(w, &"dart", EAST_SITE, Vector3.ZERO, 200.0 + 100.0 * k)).is_not_equal(NONE)
	assert_int(w.view().player_state(0).unit_count).is_equal(3)


# S4 after a placement before step 1 and after one between two steps, saved at the drain that follows (A-196 (2)): the
# hook's registration and the world bytes equal the uninterrupted run's.
func test_s4_after_a_placement_with_the_shipped_driver() -> void:
	var c: ContentSet = Ai16Kit.content()
	var setup: MatchSetup = MatchSetup.new()
	var _a: MatchSetup = setup.add(MatchSlot.make(0, 0, &"vanguard", PlayerTable.KIND_HUMAN))
	var w: SimWorld = MatchWorldBuilder.build_world(setup, c)
	var d: AiDriver = MatchWorldBuilder.make_driver(setup, c, w)
	var at: Vector3 = Vector3(0.95, 0.3, 0.05)
	assert_int(_place(w, &"dart", at, Vector3.BACK, 400.0)).is_not_equal(NONE)
	MatchWorldBuilder.register_kit_units(w, d)
	w.set_ai_hook(d)
	var _e: Array[SimEvent] = K.run(w, 20)
	assert_int(_place(w, &"dart", at, Vector3.UP, 600.0)).is_not_equal(NONE)
	assert_int(_place(w, &"autocannon_turret", at)).is_not_equal(NONE)
	_e = K.run(w, 1)
	var bytes: PackedByteArray = w.serialize()
	var d2: AiDriver = MatchWorldBuilder.make_driver(setup, c, w)
	var w2: SimWorld = SimWorld.deserialize(bytes, c, d2)
	assert_object(w2).is_not_null()
	assert_bool(w2.serialize() == bytes).is_true()
	for _i: int in 30:
		_e = K.run(w, 1)
		_e = K.run(w2, 1)
	assert_int(int(d2.stats()["registered"])).is_equal(int(d.stats()["registered"]))
	assert_int(int(d.stats()["registered"])).is_equal(4)                           # the kit Harvester, two Darts, the tower
	assert_bool(w2.serialize() == w.serialize()).is_true()


func test_start_stock_comes_from_the_rules_when_set() -> void:
	var ec: EconomyDef = WorldTestKit.content().economy
	assert_vector(_stock(-1, -1)).is_equal(Vector2i(ec.start_ore, ec.start_ice))
	assert_vector(_stock(5000, 200)).is_equal(Vector2i(5000, 200))
	assert_vector(_stock(0, -1)).is_equal(Vector2i(0, ec.start_ice))


func test_start_stock_fields_move_no_save_byte() -> void:
	var ec: EconomyDef = WorldTestKit.content().economy
	var r: MatchRules = WorldTestKit.rules()
	r.start_ore = ec.start_ore
	r.start_ice = ec.start_ice
	var a: SimWorld = K.solo_world(true, 7, r)
	var b: SimWorld = K.solo_world(true, 7)
	assert_bool(a.serialize() == b.serialize()).is_true()
	assert_int(SimSerialize.FORMAT).is_greater_equal(21)
	assert_bool(SimSerialize._RULES_STATE.has("start_ore") or SimSerialize._RULES_STATE.has("start_ice")).is_false()


func _stock(ore: int, ice: int) -> Vector2i:
	var r: MatchRules = WorldTestKit.rules()
	r.start_ore = ore
	r.start_ice = ice
	return K.solo_world(false, 7, r).economy().economy.stockpile(0)
