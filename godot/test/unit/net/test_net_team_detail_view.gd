extends GdUnitTestSuite
## NET-39 NetSimView accessors of 04 s3.7 beyond the TEST-02 contract: link's ship / pad ends (R0 B.23 A-116), the dock
## events, production and replenish rows, fields, players (PLAYER_STATUS), slot recycling, the ai_tag bytes 0 and 33
## (A-94: opaque to net) and the per-kind live lists against the roster walk.


static func _view(s: SimViewScene) -> NetSimView:
	return NetSimViewFactory.new().make(s) as NetSimView


func test_link_of_a_docked_own_ship_and_its_pad() -> void:
	var s: SimViewScene = SimViewScene.build()
	var v: NetSimView = _view(s)
	assert_int(v.link(s.c)).is_equal(s.pad)
	assert_int(v.link(s.pad)).is_equal(s.c)
	assert_bool(v.field_unknown(s.c, &"link")).is_false()
	assert_bool(v.field_unknown(s.pad, &"link")).is_false()
	assert_int(v.link(s.a)).is_equal(0)
	assert_bool(v.field_unknown(s.a, &"link")).is_false()
	assert_int(v.pad_occupant(s.pad)).is_equal(s.c)
	assert_array(Array(v.pad_queue(s.pad))).is_equal([s.a])


func test_launched_ends_the_pair_and_docked_restores_it() -> void:
	var s: SimViewScene = SimViewScene.build()
	var v: NetSimView = _view(s)
	v.detail.on_launched(EntityId.slot(s.c), EntityId.slot(s.pad))
	assert_int(v.link(s.pad)).is_equal(0)
	assert_int(v.pad_occupant(s.pad)).is_equal(0)
	v.detail.on_docked(EntityId.slot(s.a), EntityId.slot(s.pad))
	assert_int(v.link(s.a)).is_equal(s.pad)
	assert_int(v.link(s.pad)).is_equal(s.a)
	assert_int(v.pad_occupant(s.pad)).is_equal(s.a)
	v.on_roster_remove(EntityId.slot(s.a))                                  # A-116: the events' pair is cleared
	assert_int(v.detail.partner(EntityId.slot(s.pad))).is_equal(-1)


func test_an_enemy_ship_docked_before_it_entered_the_roster_has_an_unknown_link() -> void:
	var s: SimViewScene = SimViewScene.build()
	var st: EntityStore = s.world.store()
	var sb: int = EntityId.slot(s.b)
	st.flags[sb] |= EntityStore.F_DOCKED
	st.link[sb] = s.pad
	var v: NetSimView = _view(s)
	assert_int(v.link(s.b)).is_equal(0)
	assert_bool(v.field_unknown(s.b, &"link")).is_true()


func test_a_wreck_towed_before_the_client_saw_the_pair_has_an_unknown_link() -> void:
	var s: SimViewScene = SimViewScene.build()
	var st: EntityStore = s.world.store()
	var sw: int = EntityId.slot(s.wreck)
	st.visible_mask[sw] |= 1
	st.flags[sw] |= EntityStore.F_TETHERED
	st.link[sw] = s.c
	var v: NetSimView = _view(s)
	assert_int(v.link(s.wreck)).is_equal(0)
	assert_bool(v.field_unknown(s.wreck, &"link")).is_true()


func test_production_replenish_and_orders_follow_the_deltas() -> void:
	var s: SimViewScene = SimViewScene.build()
	var w: SimWorld = s.world
	var free: int = WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(700.0, 100.0), Vector3(0.0, 110.0, 0.0))
	var rig: NetViewRig = NetViewRig.new(w, s.content)
	assert_bool(rig.snap_world()).is_true()
	var cs: ClientSession = rig.add_client(0, 0)
	rig.pump(4)
	rig.send_tick(w.tick())
	rig.pump(3)
	var v: NetSimView = cs.view()
	v.sample(float(w.tick()))
	assert_array(Array(v.production_queue(s.yard))).is_empty()
	assert_int(v.auto_replenish_target(0, WorldTestKit.def_id(&"harvester"))).is_equal(2)
	assert_int(v.order_head(s.a).kind).is_equal(OrderSpec.Kind.MOVE)
	var dart: int = WorldTestKit.def_id(&"dart")
	assert_int(w.apply_command(Command.produce(0, s.yard, dart, 2)).code).is_equal(CommandResult.Code.ACCEPTED)
	for _k: int in 30:
		w.step()
	var attack: OrderSpec = OrderSpec.make(OrderSpec.Kind.ATTACK, s.b)
	assert_int(w.apply_command(Command.order(0, PackedInt32Array([free]), attack)).code).is_equal(CommandResult.Code.ACCEPTED)
	w.step()
	assert_int(w.view().order_head(free).kind).is_equal(OrderSpec.Kind.ATTACK)
	rig.tick = w.tick()
	rig.snap_world()
	rig.send_tick(rig.tick)
	rig.send_team_detail(0)
	rig.pump(3)
	v.sample(float(w.tick()))
	var local: SimView = w.view()
	assert_array(Array(v.production_queue(s.yard))).is_equal(Array(local.production_queue(s.yard)))
	assert_array(Array(v.production_queue(s.yard))).is_not_empty()
	assert_float(v.production_progress01(s.yard)).is_equal_approx(local.production_progress01(s.yard), 1.0 / 255.0)
	assert_float(local.production_progress01(s.yard)).is_greater(1.0 / 255.0)
	assert_int(v.order_head(free).kind).is_equal(OrderSpec.Kind.ATTACK)
	assert_int(v.order_head(free).target).is_equal(s.b)
	assert_int(v.order_issuer(free)).is_equal(0)


func test_fields_come_through_with_capacities_and_only_when_the_server_shows_them() -> void:
	var s: SimViewScene = SimViewScene.build()
	var fields: OreFields = s.world.economy().harvest.fields
	var k: int = fields.add(Vector3(1, 0, 0), 1000, 0.0, 100.0, 4)
	fields.amount[k] = 600.0
	var rig: TeamDetailRig = TeamDetailRig.new(s.world.view(), 0, s.content)
	rig.send(1)
	assert_int(rig.state.field_byte(k)).is_equal(-1)                        # no visibility predicate: nothing leaks
	rig.sender.field_capacity = PackedInt32Array()
	var _r: int = rig.sender.field_capacity.resize(k + 1)
	rig.sender.field_capacity[k] = 1000
	rig.sender.field_visible = func(i: int) -> bool: return i == k
	rig.send(2)
	assert_int(rig.state.field_byte(k)).is_equal(153)
	var v: NetSimView = _view(s)
	v.detail.field_capacity = rig.sender.field_capacity
	assert_int(v.field_remaining(k)).is_equal(0)                            # not received by this view
	assert_bool(v.field_unknown(s.a, &"order_head")).is_false()


func test_player_status_scores_and_other_team_defaults() -> void:
	var s: SimViewScene = SimViewScene.build()
	var v: NetSimView = _view(s)
	assert_bool(v.team_state(0).unknown).is_false()
	assert_bool(v.team_state(1).unknown).is_true()
	assert_int(v.team_state(1).ore).is_equal(0)
	assert_that(v.team_state(8)).is_null()
	assert_that(v.player_state(8)).is_null()
	assert_bool(v.player_state(1).unknown).is_true()
	assert_bool(v.player_state(0).unknown).is_false()
	assert_int(v.player_state(0).possessed).is_equal(s.a)
	var b: PackedByteArray = PlayerStatusCodec.encode(1, Protocol.PlayerStatus.DISCONNECTED_GRACE, 900, 0)
	assert_bool(v.on_team_message(b, 40)).is_true()
	assert_bool(v.player_state(1).connected).is_false()
	assert_int(v.player_state(1).disconnect_tick).is_equal(40)
	var out: PackedByteArray = PlayerStatusCodec.encode(1, Protocol.PlayerStatus.ELIMINATED_COMMANDER, 0, 0)
	assert_bool(v.on_team_message(out, 41)).is_true()
	assert_bool(v.player_state(1).eliminated).is_true()
	assert_bool(v.player_state(1).commander_rights).is_false()
	assert_bool(v.on_team_message(PackedByteArray([Protocol.PLAYER_STATUS, 99, 0, 0, 0, 0]), 42)).is_false()
	assert_that(v.player_score(0)).is_equal(Vector2i.ZERO)


func test_the_ai_tag_byte_round_trips_0_and_33() -> void:
	for tag: int in [0, 33]:
		var s: SimViewScene = SimViewScene.build()
		s.world.store().ai_tag[EntityId.slot(s.a)] = tag
		var v: NetSimView = _view(s)
		assert_int(v.ai_tag(s.a)).is_equal(tag)
		assert_bool(v.field_unknown(s.a, &"ai_tag")).is_false()


func test_a_recycled_slot_never_shows_the_previous_rows() -> void:
	var s: SimViewScene = SimViewScene.build()
	var v: NetSimView = _view(s)
	var i: int = EntityId.slot(s.a)
	assert_that(v.order_head(s.a)).is_not_null()
	var _a: bool = v.roster.add(i, EntityId.gen(s.a) + 1, v.roster.def_of(i), 0, 0)
	assert_bool(v.detail.row(TeamDetailWire.ORDERS, i).is_empty()).is_true()


func test_the_live_lists_equal_the_roster_walk_through_adds_and_removes() -> void:
	var s: SimViewScene = SimViewScene.build()
	var v: NetSimView = _view(s)
	var check: Callable = func() -> void:
		assert_array(Array(v.ships())).is_equal(Array(NetRosterQueries.of_kinds(v, 1 << NetSimView.K_SHIP)))
		assert_array(Array(v.structures())).is_equal(Array(NetRosterQueries.of_kinds(v, 1 << NetSimView.K_STRUCTURE)))
		assert_array(Array(v.wrecks())).is_equal(Array(NetRosterQueries.of_kinds(v, 1 << NetSimView.K_WRECK)))
	check.call()
	var before: int = v.ships().size()
	assert_bool(v.roster.remove(EntityId.slot(s.a), Protocol.RosterRemoveReason.DEATH)).is_true()
	check.call()
	assert_int(v.ships().size()).is_equal(before - 1)
	var _a: bool = v.roster.add(EntityId.slot(s.a), EntityId.gen(s.a), WorldTestKit.def_id(&"dart"), 0, 0)
	check.call()
	assert_int(v.ships().size()).is_equal(before)
