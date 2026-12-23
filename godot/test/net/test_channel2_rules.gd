extends GdUnitTestSuite
## NET-69 (R0 B.40 A-192, 04 s2.1): channel 2 is unsequenced, so newest-wins is a rule of the receiver, per message id and
## by the message's own tick. End to end through ClientSession over LocalTransport: a duplicate SNAPSHOT that names a
## removed index is dropped (never held, no ROSTER_GAP request), an older TEAM_STATE is ignored and a duplicate changes
## nothing, and at the TARGET preset the other channel-2 packets of a tick cost no snapshot.

const RATIO_TICKS: int = 600
const BATCHES_PER_TICK: int = 2


func _rig(model: FaultModel = null) -> NetViewRig:
	var w: SimWorld = WorldTestKit.world()
	var _c0: int = WorldTestKit.spawn(w, &"core", 0, 0, WorldTestKit.at(0.0, 0.0))
	for k: int in 4:
		var _d: int = WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(400.0 + 30.0 * k, 100.0 * k), Vector3(0.0, 60.0, 0.0))
	for _i: int in 3:
		w.step()
	return NetViewRig.new(w, WorldTestKit.content(), model)


## One client, PLAYING, with snapshots flowing.
func _playing(rig: NetViewRig) -> ClientSession:
	var cs: ClientSession = rig.add_client(0, 0)
	rig.pump(16)
	for _t: int in 30:
		_tick(rig)
	assert_int(cs.state).is_equal(ClientSession.State.PLAYING)
	return cs


func _tick(rig: NetViewRig) -> void:
	rig.world.step()
	rig.send_tick(rig.world.tick())
	rig.pump()


func test_a_duplicate_snapshot_after_a_roster_remove_is_not_held_and_requests_no_keyframe() -> void:
	var rig: NetViewRig = _rig()
	var cs: ClientSession = _playing(rig)
	var got: Array[PackedByteArray] = []
	var _c: int = cs._transport.packet.connect(func(_conn: int, _ch: int, b: PackedByteArray) -> void:
		if b[0] == Protocol.SNAPSHOT:
			got.append(b))
	_tick(rig)
	assert_int(got.size()).is_equal(1)
	assert_int(got[0].decode_u32(1)).is_equal(cs.decoder.store.newest_tick)
	var named: int = SnapRig.first_index(got[0])
	assert_bool(cs.roster_sync.roster.has(named)).is_true()
	rig.send_remove(0, named)
	rig.pump()
	assert_bool(cs.roster_sync.roster.has(named)).is_false()
	var ok: int = cs.snapshots_ok
	cs.receive(Protocol.CH_SNAPSHOT, got[0])
	assert_int(cs.held).is_equal(0)
	assert_int(cs.roster_sync.held_count()).is_equal(0)
	rig.pump(RosterSync.HOLD_TICKS + 5)                                      # a held copy would expire here
	assert_int(cs.roster_sync.requests_sent).is_equal(0)
	assert_int(cs.keyframes_applied).is_equal(0)
	assert_int(cs.snapshots_ok).is_equal(ok)
	assert_int(cs.malformed).is_equal(0)


func _team_state(tick: int, ore: int) -> PackedByteArray:
	var w: TeamStateWire = TeamStateWire.new()
	w.tick = tick
	w.ore = ore
	w.add_member(0, 3, 1)
	return TeamStateCodec.encode(w)


func test_an_older_team_state_is_ignored_and_a_duplicate_is_idempotent() -> void:
	var rig: NetViewRig = _rig()
	var cs: ClientSession = _playing(rig)
	var t: int = rig.tick + 100
	cs.receive(Protocol.CH_SNAPSHOT, _team_state(t, 700))
	assert_int(cs.view().team_state(0).ore).is_equal(700)
	var held: PackedByteArray = TeamStateCodec.encode(cs.view().team_wire)
	cs.receive(Protocol.CH_SNAPSHOT, _team_state(t - 1, 10))                 # overtaken: older after newer
	assert_array(TeamStateCodec.encode(cs.view().team_wire)).is_equal(held)
	cs.receive(Protocol.CH_SNAPSHOT, _team_state(t, 700))
	assert_array(TeamStateCodec.encode(cs.view().team_wire)).is_equal(held)
	cs.receive(Protocol.CH_SNAPSHOT, _team_state(t + 1, 710))
	assert_int(cs.view().team_state(0).ore).is_equal(710)
	assert_int(cs.malformed).is_equal(0)


## The ServerFeed order of a tick: SNAPSHOT, TEAM_STATE, then the PROJECTILE_BATCHes, each its own packet. At TARGET
## (3 % loss, 15 ms jitter, 1 % reorder) a client must still decode a snapshot on >= 0.9 of the ticks.
func test_target_keeps_the_snapshots_beside_team_state_and_two_batches_per_tick() -> void:
	for seed_value: int in [69, 70, 71]:
		var rig: NetViewRig = _rig(FaultModel.preset(FaultModel.Preset.TARGET, seed_value))
		var cs: ClientSession = _playing(rig)
		var decoded: int = 0
		for t: int in RATIO_TICKS:
			rig.world.step()
			rig.send_tick(rig.world.tick())
			rig.server.send(rig.conns[0], Protocol.CH_SNAPSHOT, rig.team_state_bytes(0), false)
			for k: int in BATCHES_PER_TICK:
				rig.server.send(rig.conns[0], Protocol.CH_SNAPSHOT, _batch(rig.tick - k), false)
			var before: int = cs.decoder.store.newest_tick
			rig.pump()
			decoded += DualListenerRig.ticks_decoded(cs.decoder.store, before)
		var ratio: float = float(decoded) / float(RATIO_TICKS)
		print("CHANNEL2 target seed=%d snapshot_ratio=%.3f" % [seed_value, ratio])
		assert_float(ratio).is_greater_equal(DualListenerRig.SNAPSHOT_RATIO_TARGET)
		assert_int(cs.malformed + cs.decoder.malformed).is_equal(0)
		assert_int(cs.roster_sync.requests_sent).is_equal(0)


func _batch(tick: int) -> PackedByteArray:
	var s: ShotBuffer = ShotBuffer.new()
	s.clear(tick)
	s.add_q(EventRig.id(5), 1, tick & 0xFF, 0, 0)
	return ProjectileBatch.encode(tick, s, PackedInt32Array([5]), 0, 1)
