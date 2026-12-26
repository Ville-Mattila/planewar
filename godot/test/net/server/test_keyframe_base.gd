extends GdUnitTestSuite
## NET-70, K7 (R0 B.43 A-210, net/keyframe/MODULE.md): a real ServerSession and ClientSession. After a KEYFRAME the
## SNAPSHOTs are deltas against it, at any age, until a newer tick is acknowledged: a joined link is never sent one
## against nothing, a late KEYFRAME is not followed by another, and nothing it held drops out of the client's frames.
## The client possesses nothing.

const PLACES: int = 30

var _rig: ServerRig
var _cs: ClientSession
var _zero_base: int = 0
var _held: Array[PackedByteArray] = []     ## channel-3 messages on their way to the client, in order
var _due: PackedInt32Array = PackedInt32Array()
var _delay: int = 0
var _deliver: Callable


## One human, `PLACES` entities of its own spread from its Core to the far side (tiers A to C).
func _setup(phase: int, model: FaultModel = null) -> void:
	var world: SimWorld = WorldTestKit.world(7)
	var _core: int = WorldTestKit.spawn(world, &"core", 0, 0, _at(0.0))
	for i: int in PLACES - 1:
		var def: StringName = &"refinery" if i % 3 == 0 else &"dart"
		var vel: Vector3 = Vector3.ZERO if i % 3 == 0 else Vector3(0.0, 0.0, 40.0)
		var _e: int = WorldTestKit.spawn(world, def, 0, 0, _at(0.1 * (i + 1), 0.0 if i % 3 == 0 else 80.0), vel)
	_rig = ServerRig.new(world, WorldTestKit.content(), null, model)
	_cs = _rig.add_client(0, 0)
	_rig.frozen[0] = 1
	_rig.step(phase)                        # shifts the client's 10 Hz ack against the server's tier periods
	_rig.frozen[0] = 0
	_zero_base = 0
	_held.clear()
	_due.clear()
	var _c: int = _rig.endpoints[0].packet.connect(_on_packet)


static func _at(angle: float, alt: float = 0.0) -> Vector3:
	return Vector3(cos(angle), sin(angle), 0.0) * (Sphere.PLANET_RADIUS + alt)


func _on_packet(_conn: int, _channel: int, b: PackedByteArray) -> void:
	if b[0] == Protocol.SNAPSHOT and b.decode_u32(5) == 0:
		_zero_base += 1


## Living structures and ships the client's newest complete frame does not hold.
func _missing() -> int:
	var f: BaselineFrame = _cs.decoder.store.frame_at(_cs.decoder.store.complete_tick)
	var view: SimView = _rig.world.view()
	var n: int = 0
	for id: int in view.structures() + view.ships():
		if f == null or f.present[EntityId.slot(id)] == 0:
			n += 1
	return n


func test_at_good_without_jitter_nothing_goes_missing_in_any_client_phase() -> void:
	for phase: int in 3:
		_setup(phase, FaultModel.preset(FaultModel.Preset.GOOD, 3))
		var checked: int = 0
		var missing: int = 0
		for t: int in 600:
			_rig.step()
			if _cs.keyframes_applied > 0:
				checked += 1
				missing += _missing()
		var peer: ServerPeer = _rig.session.peer_of_slot(0)
		assert_int(checked).is_greater(550)
		assert_int(missing).override_failure_message("phase %d: %d missing entity ticks" % [phase, missing]).is_equal(0)
		assert_int(_zero_base).override_failure_message("phase %d: %d SNAPSHOTs on base 0" % [phase, _zero_base]).is_equal(0)
		assert_int(peer.keyframes_sent).is_equal(1)
		assert_int(_cs.snapshots_ok).is_greater(540)
		assert_int(_rig.total_malformed()).is_equal(0)


## A running link gets a KEYFRAME(ALL) and then none of the client's acks arrives for `ticks`.
func test_acks_withheld_after_a_keyframe_bring_no_further_keyframe() -> void:
	for ticks: int in [40, 100]:
		_setup(0)
		assert_int(_rig.join_all(60)).is_less(60)
		_rig.step(60)
		var peer: ServerPeer = _rig.session.peer_of_slot(0)
		peer.keyframes.start(_rig.world.tick() + 1)
		_rig.frozen[0] = 1                  # the client reads it in the next step, inside the window
		_rig.step()
		_rig.frozen[0] = 0
		assert_int(peer.keyframes_sent).is_equal(2)
		var model: FaultModel = FaultModel.new()
		model.burst_loss.append(Vector2i(_rig.clock.tick(), _rig.clock.tick() + ticks))
		_rig.server.set_fault_model(model, false, true)
		var from: int = peer.snapshot_ticks
		var ok_from: int = _cs.snapshots_ok
		_rig.step(ticks)
		var skipped: int = MathX.floori_div(ticks, BaselineStore.DEPTH)     # the keyframe's ring slot
		assert_int(peer.snapshot_ticks - from).is_equal(ticks - skipped)
		assert_int(_cs.snapshots_ok - ok_from).is_equal(ticks - skipped)    # every one decoded against the keyframe
		_rig.step(90)
		assert_int(peer.keyframes_sent).is_equal(2)
		assert_int(peer.store.acked_tick).is_greater(_rig.world.tick() - 6)
		assert_int(_cs.snapshots_ok - ok_from).is_equal(peer.snapshot_ticks - from)
		assert_int(_zero_base).is_equal(0)
		assert_int(_missing()).is_equal(0)
		assert_int(_rig.total_malformed()).is_equal(0)


## Every channel-3 message (ENTITY_META, the join KEYFRAME) reaches the client `delay` ticks late; SNAPSHOTs do not.
func test_a_late_keyframe_is_the_only_one_and_snapshots_decode_after_it() -> void:
	for delay: int in [20, 36, 60, 100]:
		_setup(0)
		_delay_channel_3(delay)
		var applied_at: int = -1
		for t: int in 400:
			_release()
			_rig.step()
			if applied_at < 0 and _cs.keyframes_applied > 0:
				applied_at = t
		var peer: ServerPeer = _rig.session.peer_of_slot(0)
		assert_int(applied_at).is_greater_equal(delay)
		assert_int(peer.keyframes_sent).override_failure_message("delay %d: %d KEYFRAMEs" % [delay, peer.keyframes_sent]).is_equal(1)
		assert_int(_cs.snapshots_ok).is_greater(400 - applied_at - 30)
		assert_int(_zero_base).is_equal(0)
		assert_int(_missing()).is_equal(0)
		assert_int(_rig.total_malformed()).is_equal(0)


func _delay_channel_3(delay: int) -> void:
	_delay = delay
	var ep: LocalTransport = _rig.endpoints[0]
	for c: Dictionary in ep.packet.get_connections():
		var f: Callable = c["callable"]
		if f.get_object() == _cs:
			ep.packet.disconnect(f)
			_deliver = f
	var _e: int = ep.packet.connect(_hold)


func _hold(conn: int, channel: int, b: PackedByteArray) -> void:
	if channel != Protocol.CH_EVENTS:
		_deliver.call(conn, channel, b)
		return
	_held.append(b)
	var _p: bool = _due.push_back(_rig.steps + _delay)


func _release() -> void:
	while not _held.is_empty() and _due[0] <= _rig.steps:
		_deliver.call(LocalTransport.CLIENT_CONN, Protocol.CH_EVENTS, _held.pop_front())
		_due.remove_at(0)

