extends GdUnitTestSuite
## GD-24: the BalanceProbe (02 s18.5): it observes only, writes BAL-01..34 with a reason per null, and attributes
## damage, deaths, checkpoints and outcomes from the sim's own events.
## timing: runaway guards only (R0 B.17 A-97)

const DIR: String = "res://test/soak/configs/"


func test_the_probe_does_not_change_the_sim() -> void:
	var with_probe: SoakRunner = _runner("soak_b")
	var without: SoakRunner = _runner("soak_b")
	without.probe_enabled = false
	var _a: bool = with_probe.advance(900)
	var _b: bool = without.advance(900)
	assert_object(without.probe).is_null()
	assert_int(with_probe.probe.ticks).is_equal(900)
	assert_array(with_probe.world().serialize()).is_equal(without.world().serialize())


func test_every_bal_id_is_written_with_a_reason_for_each_null() -> void:
	var r: SoakRunner = _runner("soak_d", 1800)
	while r.advance(600):
		pass
	assert_str(r.failure).is_empty()
	var row: Dictionary = r.match_rows[0]
	var bal: Dictionary = row["bal"]
	var why: Dictionary = row["bal_null"]
	assert_int(bal.size()).is_equal(BalanceProbe.FIELDS)
	for n: int in range(1, BalanceProbe.FIELDS + 1):
		var id: String = BalanceProbe.id_of(n)
		assert_bool(bal.has(id)).override_failure_message(id).is_true()
		assert_bool(why.has(id)).override_failure_message(id).is_equal(bal[id] == null)
	assert_array(bal["BAL-32"]).has_size(2)
	assert_str(str(row["map"])).is_equal("cradle")
	assert_int((row["slots"] as Array).size()).is_equal(2)


func test_an_unbound_probe_writes_every_field_null() -> void:
	var out: Dictionary = BalanceProbe.new(&"soak_a", 1).finish(-1)
	var bal: Dictionary = out["bal"]
	assert_int(bal.size()).is_equal(BalanceProbe.FIELDS)
	assert_int((out["bal_null"] as Dictionary).size()).is_equal(BalanceProbe.FIELDS)


func test_a_hit_is_attributed_to_guns_rockets_bombs_or_a_tower() -> void:
	var p: BalanceProbe = _probed()
	var lancer: BalanceEntity = _entity(p, 9001, &"lancer", EntityStore.K_SHIP, 0)
	var bomber: BalanceEntity = _entity(p, 9002, &"bomber", EntityStore.K_SHIP, 0)
	var tower: BalanceEntity = _entity(p, 9003, &"missile_tower", EntityStore.K_STRUCTURE, 0)
	var rail: BalanceEntity = _entity(p, 9004, &"rail_lance", EntityStore.K_STRUCTURE, 0)
	var crawler: BalanceEntity = _entity(p, 9005, &"siege_crawler", EntityStore.K_GROUND, 0)
	var gun: WeaponDef = p.ctx.weapon(0, &"gun_lancer")
	var rocket: WeaponDef = p.ctx.weapon(0, &"rocket_lancer")
	assert_str(String(p.combat.source_of(lancer, EntityStore.K_SHIP, float(gun.damage_max)))).is_equal("guns")
	assert_str(String(p.combat.source_of(lancer, EntityStore.K_SHIP, float(rocket.damage_min)))).is_equal("rockets")
	assert_str(String(p.combat.source_of(lancer, EntityStore.K_STRUCTURE, 2.0))).is_equal("guns")
	assert_str(String(p.combat.source_of(lancer, EntityStore.K_STRUCTURE, float(rocket.damage_min)))).is_equal("rockets")
	assert_str(String(p.combat.source_of(bomber, EntityStore.K_STRUCTURE, 100.0))).is_equal("bombs")
	assert_str(String(p.combat.source_of(tower, EntityStore.K_SHIP, 40.0))).is_equal("towers")
	assert_str(String(p.combat.source_of(rail, EntityStore.K_STRUCTURE, 250.0))).is_equal("rail_lance")
	assert_str(String(p.combat.source_of(crawler, EntityStore.K_STRUCTURE, 120.0))).is_equal("siege_crawler")


func test_hits_and_deaths_fill_contact_causes_and_first_structure() -> void:
	var p: BalanceProbe = _probed()
	var _a: BalanceEntity = _entity(p, 9001, &"dart", EntityStore.K_SHIP, 0)
	var _b: BalanceEntity = _entity(p, 9002, &"dart", EntityStore.K_SHIP, 1)
	var _c: BalanceEntity = _entity(p, 9003, &"autocannon_turret", EntityStore.K_STRUCTURE, 1)
	var _d: BalanceEntity = _entity(p, 9004, &"core", EntityStore.K_STRUCTURE, 1)
	p.combat.on_event(_event(SimEvent.Kind.HIT, 9001, 9001, 90, 5.0))       # own damage: not a contact
	assert_int(p.combat.first_contact).is_equal(-1)
	p.combat.on_event(_event(SimEvent.Kind.HIT, 9002, 9001, 100, 10.0))     # gun kill
	p.combat.on_event(_event(SimEvent.Kind.DEATH, 9002, 9001, 100, 0.0, SimEvent.DeathCause.KILLED))
	p.combat.on_event(_event(SimEvent.Kind.HIT, 9001, 9003, 120, 10.0))     # tower kill
	p.combat.on_event(_event(SimEvent.Kind.DEATH, 9001, 9003, 120, 0.0, SimEvent.DeathCause.KILLED))
	p.combat.on_event(_event(SimEvent.Kind.DEATH, 9003, 9001, 130, 0.0, SimEvent.DeathCause.KILLED))
	p.combat.on_event(_event(SimEvent.Kind.DEATH, 9004, 9001, 200, 0.0, SimEvent.DeathCause.KILLED))
	assert_int(p.combat.first_contact).is_equal(100)
	assert_int(p.combat.deaths["ship_guns"]).is_equal(1)
	assert_int(p.combat.deaths["towers"]).is_equal(1)
	assert_int(p.combat.first_structure_tick).is_equal(130)
	assert_int(p.combat.first_structure_team).is_equal(0)
	assert_bool(p.combat.core_lost_early).is_true()


func test_a_bombed_or_rammed_or_crashed_ship_is_counted_as_such() -> void:
	var p: BalanceProbe = _probed()
	var _a: BalanceEntity = _entity(p, 9001, &"bomber", EntityStore.K_SHIP, 0)
	for id: int in [9002, 9003, 9004]:
		var _e: BalanceEntity = _entity(p, id, &"dart", EntityStore.K_SHIP, 1)
	p.combat.on_event(_event(SimEvent.Kind.BOMB_IMPACT, 9001, 0, 50, 0.0))
	p.combat.on_event(_event(SimEvent.Kind.DEATH, 9002, 9001, 50, 0.0, SimEvent.DeathCause.KILLED))
	var crash: SimEvent = _event(SimEvent.Kind.LANDING, 9003, 0, 60, 0.0)
	crash.extra = PackedByteArray([LandingGrade.Grade.CRASH, 0, 0, 0, 0])
	p.combat.on_event(crash)
	p.combat.on_event(_event(SimEvent.Kind.DEATH, 9003, 0, 60, 0.0, SimEvent.DeathCause.KILLED))
	p.combat.on_event(_event(SimEvent.Kind.DEATH, 9004, 0, 70, 0.0, SimEvent.DeathCause.DEBUG))
	assert_int(p.combat.deaths["bombs"]).is_equal(1)
	assert_int(p.combat.deaths["terrain_ram_overspeed"]).is_equal(1)
	assert_int(p.combat.deaths["other"]).is_equal(0)


func test_salvaged_and_expired_wrecks_near_a_refinery_are_counted() -> void:
	var p: BalanceProbe = _probed()
	var st: EntityStore = p.ctx.world.store()
	var refinery: Vector3 = Vector3.ZERO
	for s: int in st.structures:
		if p.ctx.def_name(st.def_id[s]) == &"refinery":
			refinery = st.pos[s]
	assert_bool(refinery == Vector3.ZERO).is_false()
	var dart: int = p.ctx.content.entity_index[&"dart"]
	for id: int in [9001, 9002, 9003]:
		var spawned: SimEvent = _event(SimEvent.Kind.WRECK_SPAWNED, id, dart, 100, 0.0)
		spawned.pos = refinery if id != 9003 else -refinery
		p.combat.on_event(spawned)
	var _a: BalanceEntity = _entity(p, 9002, &"dart", EntityStore.K_WRECK, -1)
	p.combat.on_event(_event(SimEvent.Kind.WRECK_SALVAGED, 9001, 0, 200, 0.0))
	p.combat.on_event(_event(SimEvent.Kind.DEATH, 9002, 0, 300, 0.0, SimEvent.DeathCause.EXPIRED))
	assert_dict(p.combat.wrecks_near_refinery()).is_equal({"salvaged": 1, "expired": 1, "open_at_end": 0})


func test_sorties_landings_pole_and_returns() -> void:
	var p: BalanceProbe = _probed()
	var dart: BalanceEntity = _entity(p, 9001, &"dart", EntityStore.K_SHIP, 0)
	p.flight.on_event(_event(SimEvent.Kind.LAUNCHED, 9001, 0, 300, 0.0))
	p.flight.on_event(_event(SimEvent.Kind.DOCKED, 9001, 0, 7500, 0.0))
	assert_array(Array(p.flight.sorties_s)).is_equal([240.0])
	assert_int(dart.sortie_start).is_equal(-1)
	var landing: SimEvent = _event(SimEvent.Kind.LANDING, 9001, 0, 7500, 0.0)
	landing.extra = PackedByteArray([LandingGrade.Grade.AUTO, 0, 0, 0, 0])
	p.flight.on_event(landing)
	landing.extra = PackedByteArray([LandingGrade.Grade.CLEAN, 0, 1, 0, 0])   # manual: not an autopilot dock
	p.flight.on_event(landing)
	var no_pad: SimEvent = _event(SimEvent.Kind.ORDER_FAILED, 9001, 0, 7600, 0.0, ControlMachine.OrderFail.NO_PAD)
	p.flight.on_event(no_pad)
	assert_dict(p.flight.docks).is_equal({"docked": 1, "crashed": 0, "no_pad": 1})
	p.economy.on_event(_event(SimEvent.Kind.ALERT, AlertKind.Kind.RELAY_CAPTURED, 0, 9000, 0.0))
	assert_int(p.economy.pole_first).is_equal(9000)


func test_an_expired_wreck_is_not_a_harvester_death() -> void:
	var p: BalanceProbe = _probed()
	var harvester: int = p.ctx.content.entity_index[&"harvester"]
	var none: Array[SimEvent] = []
	none.append(_event(SimEvent.Kind.WRECK_SPAWNED, 9001, harvester, 100, 0.0))
	p.on_tick(p.ctx.world.view(), none)
	p.flight.on_event(_event(SimEvent.Kind.DEATH, 9001, 0, 2800, 0.0, SimEvent.DeathCause.EXPIRED))
	assert_array(Array(p.flight.harvester_lives_s)).is_empty()
	var _h: BalanceEntity = _entity(p, 9002, &"harvester", EntityStore.K_GROUND, 0)
	p.flight.on_event(_event(SimEvent.Kind.DEATH, 9002, 0, 2800, 0.0, SimEvent.DeathCause.KILLED))
	assert_int(p.flight.harvester_lives_s.size()).is_equal(1)


func test_checkpoints_and_outcomes_of_an_ended_match() -> void:
	var p: BalanceProbe = _probed("soak_d")
	p.ctx.tick = 30000
	p.economy.end_reason = MatchJudge.EndReason.HARD_END_VALUE
	p.economy.exposure = true
	p.combat.first_structure_team = 1
	p.combat.first_contact = 4500
	p.flight.first_dart = {0: 28.0}
	p.economy.values_at_15 = PackedInt32Array([1000, 3000, 0, 0, 0, 0, 0, 0])
	var out: Dictionary = p.finish(1)
	var bal: Dictionary = out["bal"]
	assert_dict(bal["BAL-01"]).is_equal({"mode": "pvp_1v1", "length_s": 1000.0})
	assert_array(bal["BAL-02"]).is_equal([28.0, null])
	assert_float(bal["BAL-04"]).is_equal(150.0)
	assert_dict(bal["BAL-08"]).is_equal({"exposure": true, "hard_end": true})
	assert_dict(bal["BAL-09"]).is_equal({"winner_team": 1, "team_of_slot": [0, 1]})
	assert_str(str(bal["BAL-10"]["winner"])).is_equal(str(out["slots"][1]["doctrine"]))
	assert_dict(bal["BAL-23"]).is_equal({"behind_team": 0, "won": false})
	assert_dict(bal["BAL-24"]).is_equal({"first_team": 1, "won": true})
	assert_dict(bal["BAL-27"]).is_equal({"tiers": ["easy", "normal"], "winner": "normal"})
	assert_bool(bal["BAL-34"] == null).is_true()


func test_commander_only_asks_whether_the_normal_bot_won_and_fails_on_a_possession() -> void:
	var p: BalanceProbe = _probed("soak_f_commander_only")
	p.economy.end_reason = MatchJudge.EndReason.CORES_DESTROYED
	assert_dict(p.finish(0)["bal"]["BAL-34"]).is_equal({"won": true})   # match 0: slot 0 is Normal
	assert_dict(p.finish(1)["bal"]["BAL-34"]).is_equal({"won": false})
	var r: SoakRunner = _runner("soak_f_commander_only")
	var _a: bool = r.advance(2)
	r.probe.possessions = 1
	assert_bool(r.advance(1)).is_false()
	assert_str(r.failure).is_equal("commander_only: a bot possessed a unit")


func test_the_largest_share_needs_a_team_of_four() -> void:
	var p: BalanceProbe = _probed("soak_a")
	p.economy.spent_at_5 = PackedInt32Array([300, 100, 50, 50, 10, 10, 10, 10])
	assert_float(p.economy.largest_share_of_four()).is_equal_approx(0.6, 0.001)
	var q: BalanceProbe = _probed("soak_b")
	q.economy.spent_at_5 = PackedInt32Array([300, 0, 100, 0, 0, 0, 0, 0])
	assert_float(q.economy.largest_share_of_four()).is_equal(-1.0)


func test_a_dome_charge_drop_counts_as_absorbed_only_with_an_absorb() -> void:
	var p: BalanceProbe = _probed()
	var d: ShieldDomes = p.ctx.world.shields()
	assert_int(d._list.size()).is_greater(0)
	var s: int = d._list[0]
	d._charge[s] = 1000.0
	p.combat.begin_tick()
	d._charge[s] = 600.0   # a drop with no absorbed projectile (Exposure halving a cap)
	p.combat.begin_tick()
	assert_float(p.combat.absorbed).is_equal(0.0)
	d._charge[s] = 200.0
	d.absorbed_total += 1
	p.combat.begin_tick()
	assert_float(p.combat.absorbed).is_equal(400.0)


func _probed(config_name: String = "soak_b") -> BalanceProbe:
	var r: SoakRunner = _runner(config_name)
	var _a: bool = r.advance(1)
	assert_str(r.failure).is_empty()
	return r.probe


func _entity(p: BalanceProbe, id: int, def_name: StringName, kind: int, team: int) -> BalanceEntity:
	var e: BalanceEntity = p.ctx.register(id, p.ctx.content.entity_index[def_name], team)
	e.kind = kind
	e.team = team
	e.owner = maxi(team, 0)
	return e


func _event(kind: SimEvent.Kind, a: int, b: int, tick: int, value: float, reason: int = -1) -> SimEvent:
	var e: SimEvent = SimEvent.new()
	e.kind = kind
	e.a = a
	e.b = b
	e.tick = tick
	e.value = value
	if reason >= 0:
		e.extra = PackedByteArray([reason])
	return e


func _runner(config_name: String, ticks: int = 0) -> SoakRunner:
	var c: SoakConfig = SoakConfig.load_file(DIR + config_name + ".json")
	assert_str(c.error).is_empty()
	if ContentDB.content_set() == null:
		var _r: Result = ContentDB.load_all()
	return SoakRunner.new(c, ContentDB.content_set(), ticks)
