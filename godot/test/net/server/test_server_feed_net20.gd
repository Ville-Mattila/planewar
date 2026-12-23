extends GdUnitTestSuite
## NET-20 server wiring: TeamDetailSender per client (rows once per team, FULL after KEYFRAME(ALL), fields only when seen,
## NET-39), the RateGovernor per peer (NET-09: an overloaded client's tier B drops to 10 Hz), the tier re-check of the
## rolling-refresh list (NET-19 review: a unit that moved up a tier is never sent twice) and PLAYER_STATUS flags.


static func _world() -> SimWorld:
	var w: SimWorld = WorldTestKit.world()
	var _c0: int = WorldTestKit.spawn(w, &"core", 0, 0, WorldTestKit.at(0.0, 0.0))
	var _c1: int = WorldTestKit.spawn(w, &"core", 1, 1, WorldTestKit.at(0.0, 3000.0))
	var _d0: int = WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(400.0, 0.0), Vector3(0.0, 40.0, 0.0))
	return w


func _join(w: SimWorld, slots: PackedInt32Array, teams: PackedInt32Array) -> ServerRig:
	var rig: ServerRig = ServerRig.new(w, WorldTestKit.content())
	for k: int in slots.size():
		var _c: ClientSession = rig.add_client(slots[k], teams[k])
	assert_int(rig.join_all(200)).is_less(200)
	return rig


func test_team_detail_is_full_at_the_keyframe_then_deltas_gathered_once_per_team() -> void:
	var w: SimWorld = _world()
	var fields: OreFields = w.economy().harvest.fields
	var near: int = fields.add(WorldTestKit.at(0.0, 100.0).normalized(), 1000, 0.0, 50.0, 2)
	var far: int = fields.add(Vector3(-1.0, 0.0, 0.0), 1000, 0.0, 50.0, 2)
	var rig: ServerRig = _join(w, PackedInt32Array([0, 2, 1]), PackedInt32Array([0, 0, 1]))
	for cs: ClientSession in rig.clients:
		cs.view().detail.field_capacity = fields.capacity
	rig.step(60)
	var a: NetSimView = rig.clients[0].view()
	assert_bool(a.detail.received).is_true()
	assert_int(a.field_remaining(near)).is_greater(0)
	assert_int(a.detail.field_byte(far)).is_equal(-1)          # outside team vision
	assert_int(rig.clients[2].view().detail.field_byte(near)).is_equal(-1)
	var feed: TeamDetailFeed = rig.session.feed.detail
	var gathers: int = feed.gathers
	rig.step(150)                                              # 5 s: 10 periods, two teams
	assert_int(feed.gathers - gathers).is_equal(20)            # not 30: the two team-0 clients share one gather
	var sent: int = feed.messages
	assert_int(sent).is_greater_equal(3)
	var dart: int = 0
	for id: int in w.view().ships():
		dart = id
	var spec: OrderSpec = OrderSpec.new()
	spec.kind = OrderSpec.Kind.MOVE
	spec.point = WorldTestKit.at(200.0, 300.0)
	assert_int(w.apply_command(Command.order(0, PackedInt32Array([dart]), spec)).code).is_equal(CommandResult.Code.ACCEPTED)
	rig.step(40)
	assert_int(feed.messages).is_greater(sent)
	for k: int in 2:                                           # both members hold the order row; the other team none
		var head: OrderSpec = rig.clients[k].view().detail.head_spec(EntityId.slot(dart))
		assert_object(head).is_not_null()
		assert_int(head.kind).is_equal(OrderSpec.Kind.MOVE)
	assert_object(rig.clients[2].view().detail.head_spec(EntityId.slot(dart))).is_null()
	assert_int(rig.total_malformed()).is_equal(0)


func test_an_overloaded_client_drops_tier_b_to_10_hz_and_the_others_keep_15() -> void:
	var rig: ServerRig = _join(_world(), PackedInt32Array([0, 1]), PackedInt32Array([0, 1]))
	rig.step(30)
	var slow: ServerPeer = rig.session.peer_of_slot(0)
	var other: ServerPeer = rig.session.peer_of_slot(1)
	var junk: PackedByteArray = PackedByteArray()
	var _r: int = junk.resize(1150)
	junk[0] = 0xEE                                             # reserved id: the client drops it
	for _i: int in 90:
		slow.link.transport.send(slow.link.conn, Protocol.CH_SNAPSHOT, junk, false)
		rig.step()
	assert_int(slow.governor.level).is_not_equal(RateGovernor.Level.NORMAL)
	assert_int(slow.interest.b_period).is_equal(RateGovernor.B_PERIOD_REDUCED)
	assert_int(other.governor.level).is_equal(RateGovernor.Level.NORMAL)
	assert_int(other.interest.b_period).is_equal(InterestClient.B_PERIOD)
	var b_ticks: PackedInt32Array = PackedInt32Array([0, 0])
	for _i: int in 30:
		slow.link.transport.send(slow.link.conn, Protocol.CH_SNAPSHOT, junk, false)
		rig.step()
		b_ticks[0] += int(slow.interest.b_tick)
		b_ticks[1] += int(other.interest.b_tick)
	assert_array(Array(b_ticks)).is_equal([10, 15])


func test_a_unit_that_moved_up_from_tier_c_is_never_sent_twice_in_a_snapshot() -> void:
	var w: SimWorld = _world()
	var rig: ServerRig = _join(w, PackedInt32Array([0]), PackedInt32Array([0]))
	var dart: int = 0
	for id: int in w.view().ships():
		dart = id
	assert_int(w.apply_command(Command.possess(0, dart)).code).is_equal(CommandResult.Code.ACCEPTED)   # the dart is tier A
	rig.step(200)                                              # past the 5 s refresh hold of the join KEYFRAME
	var p: ServerPeer = rig.session.peer_of_slot(0)
	var ok: int = rig.clients[0].snapshots_ok
	var up: int = EntityId.slot(dart)
	var injected: int = 0
	for _i: int in 200:
		if p.interest.tier_of(up) == InterestClient.Tier.A and not p.interest.c_set.has(up):
			var _a: bool = p.interest.c_set.push_back(up)      # as of the last C tick it was still in C
			p.interest.c_set.sort()
			injected += 1
		rig.step()
	assert_int(injected).is_greater(5)
	assert_int(rig.clients[0].snapshots_ok).is_greater(ok + 150)
	assert_int(rig.total_malformed()).is_equal(0)


func test_player_status_flags_follow_the_adjutant() -> void:
	var w: SimWorld = _world()
	var rig: ServerRig = _join(w, PackedInt32Array([0, 1]), PackedInt32Array([0, 1]))
	assert_int(w.apply_command(Command.set_adjutant(0, true, ReconnectFlow.ECONOMY_PROFILE, 1)).code) \
			.is_equal(CommandResult.Code.ACCEPTED)
	var got: Array[int] = [-1]
	var _c: int = rig.endpoints[1].packet.connect(func(_conn: int, _channel: int, b: PackedByteArray) -> void:
		var out: PackedInt32Array = PackedInt32Array()
		if b[0] == Protocol.PLAYER_STATUS and PlayerStatusCodec.decode(b, out) and out[0] == 0:
			got[0] = out[3])
	rig.step(20)
	assert_int(got[0]).is_equal(Protocol.PSTATUS_AUTO_ECONOMY | Protocol.PSTATUS_ADJUTANT_ON)
