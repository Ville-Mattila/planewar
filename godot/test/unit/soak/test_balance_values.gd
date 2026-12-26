extends GdUnitTestSuite
## GD-24: the BalanceProbe's values against hand-computed ones, on a scripted 1v1 (cradle slots 0 and 2, Vanguard mirror,
## start kit of 02 C2-14): the store is posed by hand and the probe's parts are called at chosen ticks.
## timing: runaway guards only (R0 B.17 A-97)

const HZ: int = 30
const R: float = Sphere.PLANET_RADIUS

var _p: BalanceProbe
var _placed: int = 0


func before_test() -> void:
	var c: SoakConfig = SoakConfig.load_file("res://test/soak/configs/soak_b.json")
	var vanguard: Array[StringName] = [&"vanguard", &"vanguard"]
	c.doctrines = vanguard
	c.doctrine_mode = ""
	if ContentDB.content_set() == null:
		var _r: Result = ContentDB.load_all()
	var runner: SoakRunner = SoakRunner.new(c, ContentDB.content_set())
	var _a: bool = runner.advance(1)
	assert_str(runner.failure).is_empty()
	_p = runner.probe


func test_checkpoints_of_the_first_dart_outpost_and_bomber() -> void:
	var _d: int = _spawn(&"dart", 0, 100.0)
	var _b: int = _spawn(&"bomber", 2, 100.0)
	_p.ctx.tick = 30 * HZ
	_p.flight._sample()
	var outpost: BalanceEntity = _entity(9001, &"outpost", EntityStore.K_STRUCTURE, 2, 1)
	_p.economy.on_event(_event(SimEvent.Kind.BUILD_DONE, outpost.id, 0, 180 * HZ))
	var bal: Dictionary = _p.finish(-1)["bal"]
	assert_array(bal["BAL-02"]).is_equal([30.0, null])
	assert_array(bal["BAL-03"]).is_equal([null, 180.0])
	assert_float(bal["BAL-06"]).is_equal(30.0)


func test_ore_of_ships_and_towers_by_type_at_doctrine_cost() -> void:
	var defs: Array = [[9001, &"dart", 0], [9002, &"dart", 2], [9003, &"lancer", 2]]
	for d: Array in defs:
		var id: int = d[0]
		var name_key: StringName = d[1]
		var owner: int = d[2]
		var _e: BalanceEntity = _entity(id, name_key, EntityStore.K_SHIP, owner, 0)
		_p.economy.on_event(_event(SimEvent.Kind.SPAWN, id, 0, 30))
	var towers: Array = [[9004, &"autocannon_turret"], [9005, &"flak_battery"], [9006, &"rail_lance"]]
	for d: Array in towers:
		var id: int = d[0]
		var name_key: StringName = d[1]
		var _e: BalanceEntity = _entity(id, name_key, EntityStore.K_STRUCTURE, 0, 0)
		_p.economy.on_event(_event(SimEvent.Kind.BUILD_STARTED, id, 0, 30))
	var bal: Dictionary = _p.finish(-1)["bal"]
	assert_dict(bal["BAL-11"]).is_equal({"dart": 300, "lancer": 300, "bomber": 0, "scout": 0, "hauler": 0})
	assert_dict(bal["BAL-12"]).is_equal(
		{"autocannon_turret": 200, "flak_battery": 300, "missile_tower": 0, "rail_lance": 900})


func test_stockpile_shares_unspent_ore_and_power() -> void:
	var w: SimWorld = _p.ctx.world
	var pools: PlayerTable = w._players
	pools.team_ore[0] = 4500   # Core 3,000 + Refinery 1,500: at the cap
	pools.team_ore[1] = 900
	pools.team_ice[0] = 30     # under 40
	pools.team_ice[1] = 300
	_sample_at(1)              # start kit: 20 power for 20 drawn, not below 1.0
	var _f: int = _spawn(&"flak_battery", 2, 0.0)        # team 1: 20 / 26
	var _a: int = _spawn(&"rail_lance", 0, 0.0)          # team 0: 20 / 50
	var _b: int = _spawn(&"rail_lance", 0, 0.0)
	pools.team_ore[0] = 100
	_sample_at(2)
	_sample_at(600)
	var bal: Dictionary = _p.finish(-1)["bal"]
	assert_array(bal["BAL-17"]).is_equal([1.0, 0.0])
	assert_dict(bal["BAL-18"]).is_equal({"at_cap": [0.333, 0.0], "peak_share": [1.0, 0.2]})
	assert_dict(bal["BAL-19"]).is_equal({"10": [100, 900], "20": null})
	assert_dict(bal["BAL-20"]).is_equal({"below_1": [0.667, 0.667], "below_half": [0.667, 0.0]})


func test_the_unit_cap_share() -> void:
	_sample_at(1)
	for i: int in 79:   # with the start Harvester: 80 units, the standard cap
		var _d: int = _spawn(&"dart", 0, 100.0)
	_sample_at(2)
	assert_float(_p.finish(-1)["bal"]["BAL-28"]).is_equal(0.5)


func test_income_is_gross_so_a_full_pool_changes_nothing() -> void:
	var w: SimWorld = _p.ctx.world
	var st: EntityStore = w.store()
	w._players.team_ore[0] = 4500
	var harvester: int = _find(&"harvester", 0, st.ground)
	_tick_at(240 * HZ)                       # opens the 4:00-5:00 window, after that second's trickle
	st.cargo[harvester] = 300.0
	_tick_at(240 * HZ + 3)
	st.cargo[harvester] = 0.0                # unloaded into a full pool
	_tick_at(240 * HZ + 6)
	var _h: BalanceEntity = _entity(9001, &"hauler", EntityStore.K_SHIP, 2, 1)
	_p.economy.on_event(_event(SimEvent.Kind.SALVAGE_DELIVERED, 9001, 0, 250 * HZ, 45.0))
	for second: int in range(241, 301):      # 60 Core trickles of 1 Ore
		_tick_at(second * HZ)
	var bal: Dictionary = _p.finish(-1)["bal"]
	assert_dict(bal["BAL-21"]).is_equal({"5": [360, 105], "10": null, "20": null})
	assert_dict(bal["BAL-22"]).is_equal({"salvage_ore": 45, "income_ore": 467})


func test_flight_bands_harvester_lifetimes_and_wrecks() -> void:
	var soft: float = _p.ctx.content.rules.ceiling_soft_m
	for agl: float in [100.0, 300.0, 600.0, 600.0]:
		var _d: int = _spawn(&"dart", 0, agl)
	var _f: int = _spawn(&"lancer", 2, soft + 500.0)   # over the ceiling even from a deep crater floor
	_p.flight._sample()
	var _h: BalanceEntity = _entity(9001, &"harvester", EntityStore.K_GROUND, 0, 0)
	_h.born_tick = 30 * HZ
	_p.flight.on_event(_event(SimEvent.Kind.DEATH, 9001, 0, 90 * HZ, 0.0, SimEvent.DeathCause.KILLED))
	_p.ctx.tick = 120 * HZ
	var bal: Dictionary = _p.finish(-1)["bal"]
	assert_dict(bal["BAL-25"]).is_equal({"deck": 1, "low": 1, "high": 2, "fade": 1})
	assert_dict(bal["BAL-26"]).is_equal({"died_s": [60.0], "alive_age_s": [120.0, 120.0], "alive_at_end": 2})
	assert_dict(bal["BAL-30"]).is_equal({"salvaged": 0, "expired": 0, "open_at_end": 0})
	assert_bool(bal["BAL-29"] == null).is_true()


func test_return_reasons_follow_the_rtb_terms() -> void:
	var st: EntityStore = _p.ctx.world.store()
	var dart: int = _spawn(&"dart", 0, 100.0)
	var bomber: int = _spawn(&"bomber", 0, 100.0)
	for s: int in [dart, bomber]:
		var sd: ShipDef = _p.ctx.defs.ship(0, st.def_id[s])
		st.fuel[s] = sd.fuel_s
		st.ammo[s] = 100
		st.bombs[s] = 0
	var d: BalanceEntity = _p.ctx.register(st.id_of(dart), st.def_id[dart], 0)
	var b: BalanceEntity = _p.ctx.register(st.id_of(bomber), st.def_id[bomber], 0)
	assert_str(_p.flight._trigger(d, dart)).is_equal("other")     # no bombs, but its gun has rounds
	assert_str(_p.flight._trigger(b, bomber)).is_equal("ammo")    # a Bomber's run is done
	st.ammo[dart] = 0
	assert_str(_p.flight._trigger(d, dart)).is_equal("ammo")
	st.hp[dart] = 1.0
	assert_str(_p.flight._trigger(d, dart)).is_equal("hp")
	st.fuel[dart] = 1.0
	assert_str(_p.flight._trigger(d, dart)).is_equal("fuel")


func test_damage_is_what_was_applied_and_a_ram_is_a_contact() -> void:
	var st: EntityStore = _p.ctx.world.store()
	var refinery: int = _find(&"refinery", 2, st.structures)
	st.hp[refinery] = 100.0
	_p.combat.end_tick()
	var _a: BalanceEntity = _entity(9001, &"bomber", EntityStore.K_SHIP, 0, 0)
	for i: int in 2:
		_p.combat.on_event(_event(SimEvent.Kind.HIT, st.id_of(refinery), 9001, 60, 80.0))
	assert_int(_p.finish(-1)["bal"]["BAL-14"]["bombs"]).is_equal(100)
	var _b: BalanceEntity = _entity(9002, &"dart", EntityStore.K_SHIP, 2, 1)
	_p.combat.first_contact = -1
	_p.combat.on_event(_event(SimEvent.Kind.DEATH, 9002, 9001, 75 * HZ, 0.0, SimEvent.DeathCause.KILLED))
	assert_float(_p.finish(-1)["bal"]["BAL-04"]).is_equal(75.0)   # no HIT: DamageSink.destroy


func test_transit_survives_the_loss_of_a_core() -> void:
	var st: EntityStore = _p.ctx.world.store()
	st.def_id[_find(&"core", 2, st.structures)] = st.def_id[_find(&"refinery", 2, st.structures)]
	var transit: Array = _p.finish(0)["bal"]["BAL-32"]
	assert_array(transit).has_size(2)
	var expected: float = PI * 0.5 * R / (110.0 * 1.15)   # a quarter great circle at a Vanguard Dart's cruise
	assert_float(transit[0]).is_equal_approx(expected, 1.0)


func _spawn(name_key: StringName, slot: int, agl: float) -> int:
	var w: SimWorld = _p.ctx.world
	var st: EntityStore = w.store()
	var at: Vector3 = st.pos[_find(&"core", slot, st.structures)].normalized()
	var def_id: int = _p.ctx.content.entity_index[name_key]
	if agl <= 0.0:   # a structure: on free ground beside the base
		_placed += 1
		var side: Vector3 = Sphere.tangent_frame(at).x
		at = (at * R + side * 150.0 * float(_placed)).normalized()
	var id: int = w.spawn_placed(slot, def_id, at * R, Sphere.tangent_frame(at).x, agl, EntityId.NULL_ID)
	assert_int(id).is_not_equal(EntityId.NULL_ID)
	var s: int = EntityId.slot(id)
	if st.kind[s] == EntityStore.K_SHIP:
		st.pos[s] = at * (R + w.view().terrain_height(at) + agl)
		st.flags[s] = st.flags[s] & ~(EntityStore.F_DOCKED | EntityStore.F_LANDED)
	return s


func _find(name_key: StringName, slot: int, list: PackedInt32Array) -> int:
	var st: EntityStore = _p.ctx.world.store()
	for s: int in list:
		if st.owner[s] == slot and _p.ctx.def_name(st.def_id[s]) == name_key:
			return s
	fail("no %s of slot %d" % [name_key, slot])
	return 0


func _sample_at(second: int) -> void:
	_tick_at(second * HZ)


func _tick_at(tick: int) -> void:
	_p.ctx.tick = tick
	_p.economy.on_tick()


func _entity(id: int, name_key: StringName, kind: int, owner: int, team: int) -> BalanceEntity:
	var e: BalanceEntity = _p.ctx.register(id, _p.ctx.content.entity_index[name_key], team)
	e.kind = kind
	e.owner = owner
	e.team = team
	return e


func _event(kind: SimEvent.Kind, a: int, b: int, tick: int, value: float = 0.0, reason: int = -1) -> SimEvent:
	var e: SimEvent = SimEvent.new()
	e.kind = kind
	e.a = a
	e.b = b
	e.tick = tick
	e.value = value
	if reason >= 0:
		e.extra = PackedByteArray([reason])
	return e
