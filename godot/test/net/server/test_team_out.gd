extends GdUnitTestSuite
## NET-70 (R0 B.42 A-209, 04 s13.3, 02 s12.1): eliminated players become spectators in place. A defeated team's members
## get the all-seeing view on their own links with no delay, keep seat, session, secret and team, command nothing, and
## everyone is told TEAM_OUT; the other teams play on.


func _joined(rules: MatchRules = null) -> TeamOutRig:
	var t: TeamOutRig = TeamOutRig.new(rules)
	assert_int(t.run.rig.join_all(200)).is_less(200)
	t.step(60)
	return t


func test_a_defeated_team_of_three_watches_in_place_and_the_others_play_on() -> void:
	var t: TeamOutRig = _joined()
	var session: ServerSession = t.run.rig.session
	var own: int = t.find(&"dart", 0)
	var mate: int = t.find(&"dart", 3)
	var foe: int = t.find(&"dart", 1)
	var third: int = t.find(&"core", 2)
	assert_bool(t.holds(0, foe)).is_false()                       # fogged while it plays
	var _o: int = t.client(3).send_command(Command.order(3, PackedInt32Array([mate]), _move()))
	var _p: int = t.client(0).send_command(Command.possess(0, own))
	t.step(10)
	assert_int(session.possessed_of(0)).is_equal(own)
	assert_bool(t.client(0).prediction.flying()).is_true()
	var order: int = t.world.view().order_head(mate).kind
	assert_int(t.detail_rows[0]).is_greater(0)                    # a team row (that order): "scores only" below can fail
	# Its own Core lost while the team still has one: ELIMINATED_COMMANDER, but still a player.
	t.kill_core(0)
	t.step(20)
	assert_bool(t.peer(0).team_out).is_false()
	assert_int(t.flags_of(1, 0) & Protocol.PSTATUS_TEAM_OUT).is_equal(0)
	assert_int(t.client(1).view().players.status[0]).is_equal(Protocol.PlayerStatus.ELIMINATED_COMMANDER)
	# Member 3 is away when the last Core falls.
	t.run.online[3] = 0
	t.run.cut(3)
	t.step(5)
	session.spectators.max_count = 1
	var id0: int = t.client(0).welcome.session_id
	var id3: int = t.client(3).welcome.session_id
	t.clear()
	t.kill_core(3)
	t.step(1)
	assert_int(session.phase).is_equal(Protocol.SessionPhase.PLAYING)
	assert_bool(t.peer(0).team_out).is_true()
	assert_int(session.possessed_of(0)).is_equal(EntityId.NULL_ID)   # the sim released it in the defeat's tick
	assert_bool(t.peer(1).team_out).is_false()
	t.step(30)                                                    # at most one tier-C period: no delay
	assert_bool(t.client(0).prediction.flying()).is_false()
	assert_object(t.peer(0).delayed).is_null()
	assert_bool(t.peer(0).interest.spectator).is_true()
	assert_bool(t.peer(0).audience.all_seeing).is_true()          # Spectators.watch: events and shots of every team
	assert_bool(t.peer(1).audience.all_seeing).is_false()
	assert_bool(t.run.log[0].has(Protocol.KEYFRAME)).is_true()
	assert_bool(t.run.log[1].has(Protocol.KEYFRAME)).is_false()
	assert_bool(t.holds(0, foe) and t.holds(0, third)).is_true()
	assert_array(t.wrong_records(0)).is_empty()
	# Visibility only: team, seat, session stay.
	assert_int(t.peer(0).store.team).is_equal(0)
	assert_int(t.client(0).decoder.store.team).is_equal(0)
	assert_int(t.client(0).welcome.team).is_equal(0)
	assert_int(session.seat_key[session.seat_slot.find(0)]).is_equal(t.peer(0).key)
	assert_int(t.client(0).welcome.session_id).is_equal(id0)
	# TEAM_OUT for every slot of the team (the away human and the bot too) to every peer, and only for them.
	for k: int in 3:
		for slot: int in [0, 3, 4]:
			assert_int(t.flags_of(k, slot) & Protocol.PSTATUS_TEAM_OUT).is_equal(Protocol.PSTATUS_TEAM_OUT)
		for slot: int in [1, 2]:
			assert_int(t.flags_of(k, slot) & Protocol.PSTATUS_TEAM_OUT).is_equal(0)
	assert_int(t.client(1).view().players.status[4]).is_equal(Protocol.PlayerStatus.ELIMINATED_COMMANDER)
	# Not one of the spectators_max.
	assert_int(session.spectators.live(session)).is_equal(0)
	var watcher: SpectatorRig = SpectatorRig.new(t.run.rig)
	var extra: ClientSession = watcher.add()
	for _i: int in 20:
		t.step()
		extra.tick()
	assert_int(extra.refuse_reason).is_equal(-1)
	assert_int(session.spectators.live(session)).is_equal(1)
	# Commands refused, TEAM_STATE stopped, TEAM_DETAIL scores only, a late INPUT dropped; orders run on.
	t.clear()
	var inputs_seen: int = t.peer(0).inputs.accepted + t.peer(0).inputs.rejected_epoch + t.peer(0).inputs.rejected_window
	var applied: int = session.commands_applied
	t.run.rig.send_input(0, PilotInput.new())
	var _c: int = t.client(0).send_command(Command.possess(0, own))
	var _d: int = t.client(0).send_command(Command.order(0, PackedInt32Array([own]), _move()))
	var _f: int = t.client(0).send_command(Command.set_adjutant(0, true, 0, AdjutantParams.TOGGLES_ALL))
	var _e: int = t.client(1).send_command(Command.order(1, PackedInt32Array([foe]), _move()))
	t.step(40)
	assert_array(t.results[0]).is_equal([CommandResult.Code.REJECTED_NO_RIGHTS, CommandResult.Code.REJECTED_NO_RIGHTS,
			CommandResult.Code.REJECTED_NO_RIGHTS])
	assert_int(session.commands_applied).is_equal(applied + 1)    # team 1's order
	assert_int(t.peer(0).inputs.accepted + t.peer(0).inputs.rejected_epoch + t.peer(0).inputs.rejected_window).is_equal(inputs_seen)
	assert_bool(t.run.log[0].has(Protocol.TEAM_STATE)).is_false()
	assert_bool(t.run.log[1].has(Protocol.TEAM_STATE)).is_true()
	assert_int(t.detail_rows[0]).is_equal(0)
	assert_int(t.world.view().order_head(mate).kind).is_equal(order)
	# The camera hints are read.
	var ep: LocalTransport = t.run.rig.endpoints[0]
	ep.send(LocalTransport.CLIENT_CONN, Protocol.CH_CONTROL, SessionCodec.encode_spectate_follow(foe), true)
	t.step(3)
	assert_int(t.peer(0).follow_id).is_equal(foe)
	assert_int(t.peer(0).interest.follow).is_equal(EntityId.slot(foe))
	# The mate's ordered Dart, still skidding, is brought to rest before the two rejoins: a ship creeping under 1 m/s
	# is dead-reckoned between tier-C records, just over the 1 m a resting one gets.
	t.world.store().vel[EntityId.slot(mate)] = Vector3.ZERO
	t.step(15)
	assert_float(t.world.view().vel(mate).length()).is_less(0.05)
	# A connected member reconnects: the same seat and session by its secret, the same view, told TEAM_OUT again.
	t.clear()
	t.run.cut(0)
	assert_int(t.run.until_playing(0, 100)).is_less(100)
	t.step(30)
	assert_int(t.client(0).welcome.session_id).is_equal(id0)
	_assert_watching(t, 0, foe, third)
	assert_int(t.flags_of(0, 0) & Protocol.PSTATUS_TEAM_OUT).is_equal(Protocol.PSTATUS_TEAM_OUT)
	# The member that was away gets the view at its next join.
	t.run.online[3] = 1
	assert_int(t.run.until_playing(3, 600)).is_less(600)
	t.step(30)
	assert_int(t.client(3).welcome.session_id).is_equal(id3)
	_assert_watching(t, 3, foe, third)
	assert_int(t.flags_of(3, 4) & Protocol.PSTATUS_TEAM_OUT).is_equal(Protocol.PSTATUS_TEAM_OUT)
	assert_int(t.run.rig.total_malformed()).is_equal(0)


func _assert_watching(t: TeamOutRig, k: int, foe: int, third: int) -> void:
	assert_bool(t.peer(k).team_out and t.peer(k).interest.spectator).is_true()
	assert_int(t.client(k).welcome.team).is_equal(0)
	assert_int(t.peer(k).store.team).is_equal(0)
	assert_bool(t.holds(k, foe) and t.holds(k, third)).is_true()
	assert_array(t.wrong_records(k)).is_empty()
	assert_bool(t.run.log[k].has(Protocol.TEAM_STATE)).is_false()  # nor in the join keyframe's block
	assert_int(t.detail_rows[k]).is_equal(0)                        # nor team rows in its TEAM_DETAIL(FULL)
	var before: int = t.run.rig.session.commands_applied
	var _c: int = t.client(k).send_command(Command.possess(k, t.find(&"dart", k)))
	t.step(5)
	assert_int(t.run.rig.session.commands_applied).is_equal(before)


func test_a_team_that_surrenders_watches_too() -> void:
	var rules: MatchRules = WorldTestKit.rules()
	rules.tick_hz = 1                                             # the surrender clock in ticks = seconds
	var t: TeamOutRig = TeamOutRig.new(rules)
	assert_int(t.run.rig.join_all(200)).is_less(200)
	t.step(WorldTestKit.content().match_rules.surrender_min_s)
	var _a: int = t.client(1).send_command(CommandPayload.simple(1, Command.Kind.SURRENDER, 0))
	t.step(20)
	assert_array(t.results[1]).is_empty()
	assert_int(t.run.rig.session.phase).is_equal(Protocol.SessionPhase.PLAYING)
	assert_bool(t.peer(1).team_out and t.peer(1).interest.spectator).is_true()
	assert_bool(t.holds(1, t.find(&"core", 2))).is_true()
	assert_int(t.flags_of(0, 1) & Protocol.PSTATUS_TEAM_OUT).is_equal(Protocol.PSTATUS_TEAM_OUT)
	for slot: int in [0, 2, 3]:
		assert_bool(t.peer(slot).team_out).is_false()


func test_an_open_hand_over_request_lapses_at_the_defeat() -> void:
	var t: TeamOutRig = _joined()
	var own: int = t.find(&"dart", 0)
	var _p: int = t.client(0).send_command(Command.possess(0, own))
	t.step(10)
	var _r: int = t.client(3).send_command(CommandPayload.simple(3, Command.Kind.REQUEST_POSSESS, own))
	t.step(5)
	var control: ControlMachine = t.world.get("_control") as ControlMachine
	assert_int(control.request_from(own)).is_equal(3)
	t.kill_core(0)
	t.kill_core(3)
	t.step(1)
	assert_int(control.request_from(own)).is_equal(-1)


func test_a_loaded_match_still_knows_who_is_out_when_they_rejoin() -> void:
	var t: TeamOutRig = _joined()
	t.kill_core(1)
	t.step(5)
	assert_int(t.run.rig.session.team_out.mask).is_equal(1 << 1)
	var driver: AiDriver = AiDriver.new()
	driver.bind_profiles(WorldTestKit.content())
	var world: SimWorld = SimWorld.deserialize(t.world.serialize(), WorldTestKit.content(), driver)
	assert_object(world).is_not_null()
	var loaded: TeamOutRig = TeamOutRig.new(null, world)         # a new session: the elimination event is in the past
	assert_int(loaded.run.rig.join_all(200)).is_less(200)
	loaded.step(60)
	assert_int(loaded.run.rig.session.team_out.mask).is_equal(1 << 1)
	assert_bool(loaded.peer(1).team_out and loaded.peer(1).interest.spectator).is_true()
	assert_bool(loaded.holds(1, loaded.find(&"core", 2))).is_true()
	assert_int(loaded.flags_of(0, 1) & Protocol.PSTATUS_TEAM_OUT).is_equal(Protocol.PSTATUS_TEAM_OUT)
	for slot: int in [0, 2, 3]:
		assert_bool(loaded.peer(slot).team_out).is_false()


func test_no_switch_when_the_match_ends_in_the_same_tick() -> void:
	var t: TeamOutRig = _joined()
	t.clear()
	t.kill_core(1)
	t.kill_core(2)                                                # teams 1 and 2 fall together: team 0 wins
	t.step(30)
	assert_int(t.run.rig.session.phase).is_equal(Protocol.SessionPhase.ENDED)
	assert_int(t.run.rig.session.team_out.mask).is_equal(0)
	for k: int in TeamOutRig.HUMANS:
		assert_bool(t.peer(k).team_out).is_false()
		assert_bool(t.run.log[k].has(Protocol.KEYFRAME)).is_false()
		for slot: int in TeamOutRig.HUMANS:
			assert_int(t.flags_of(k, slot) & Protocol.PSTATUS_TEAM_OUT).is_equal(0)


static func _move() -> OrderSpec:
	var o: OrderSpec = OrderSpec.new()
	o.kind = OrderSpec.Kind.MOVE
	o.point = TeamOutRig.site(3, 0.1, 60.0)
	return o
