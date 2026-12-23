extends GdUnitTestSuite
## NET-15 (04 s7, s2.2, s4.3; R0 B.19 A-101, C2-04): ServerSession over LocalTransport with real ClientSessions.
## Join order on channel 3 is ENTITY_META -> KEYFRAME(ALL) -> TEAM_DETAIL(FULL) and the client applies the KEYFRAME on
## arrival (no MISSING_ROSTER hold); REQUEST_KEYFRAME(ROSTER_GAP) gets META -> KEYFRAME(ROSTER_REPAIR) with no
## TEAM_DETAIL after; the AiDriver runs only inside SimWorld.step() (TickBudget phase SIM) and add_bot forwards to
## AiDriver.schedule_bot; phase timings are exported; HELLO refusals (version, full); a recording gets PROJECTILES frames.

const DARTS: int = 4


class SpyDriver extends AiDriver:
	var budget: TickBudget = null
	var calls: int = 0
	var outside: int = 0
	var events_seen: int = 0
	var scheduled: PackedInt32Array = PackedInt32Array()
	var forwarded: PackedStringArray = PackedStringArray()

	func on_tick(tick: int, view: SimView, sink: CommandSinkBase) -> void:
		calls += 1
		if budget == null or budget.current != TickBudget.Phase.SIM:
			outside += 1
		super.on_tick(tick, view, sink)

	func on_event(ev: SimEvent) -> void:
		events_seen += 1
		if budget == null or budget.current != TickBudget.Phase.SIM:
			outside += 1
		super.on_event(ev)

	func add_bot(slot: int, profile_id: StringName) -> void:
		var _a: bool = forwarded.push_back("%d:%s" % [slot, profile_id])
		super.add_bot(slot, profile_id)

	func schedule_bot(slot: int, tier: int) -> void:
		var _p: bool = scheduled.push_back(slot * 10 + tier)
		super.schedule_bot(slot, tier)


static func _world() -> SimWorld:
	var w: SimWorld = WorldTestKit.world()
	var _c0: int = WorldTestKit.spawn(w, &"core", 0, 0, WorldTestKit.at(0.0, 0.0))
	var _c1: int = WorldTestKit.spawn(w, &"core", 1, 1, WorldTestKit.at(0.0, 600.0))
	for k: int in DARTS:
		var _d: int = WorldTestKit.spawn(w, &"dart", k & 1, k & 1, WorldTestKit.at(400.0 + 30.0 * k, 100.0 * k),
				Vector3(0.0, 40.0, 0.0))
	return w


static func _darts(w: SimWorld, owner: int) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for id: int in w.view().ships():
		if w.view().owner(id) == owner:
			var _p: bool = out.push_back(id)
	return out


func test_join_sends_meta_then_keyframe_then_team_detail_full_and_the_keyframe_applies_on_arrival() -> void:
	var rig: ServerRig = ServerRig.new(_world(), WorldTestKit.content())
	var _a: ClientSession = rig.add_client(0, 0)
	var _b: ClientSession = rig.add_client(1, 1)
	var applied_at: PackedInt32Array = PackedInt32Array([-1, -1])
	for _i: int in 12:
		rig.step()
		for k: int in 2:
			if applied_at[k] < 0 and rig.clients[k].keyframes_applied > 0:
				applied_at[k] = rig.steps
	for k: int in 2:
		var cs: ClientSession = rig.clients[k]
		assert_int(cs.state).is_equal(ClientSession.State.PLAYING)
		var ids: PackedInt32Array = rig.ch3_ids(k)
		var kf: int = ids.find(Protocol.KEYFRAME)
		assert_int(kf).is_greater(0)
		for j: int in kf:
			assert_int(ids[j]).is_equal(Protocol.ENTITY_META)          # nothing but META before the join KEYFRAME
		assert_int(rig.ch3[k][kf] >> 8).is_equal(Protocol.KeyframeScope.ALL)
		assert_int(ids[kf + 1]).is_equal(Protocol.TEAM_DETAIL)
		assert_int(rig.ch3[k][kf + 1] >> 8).is_equal(Protocol.TEAM_DETAIL_FULL)
		assert_int(applied_at[k]).is_equal(rig.ch3_tick[k][kf])         # decoded in the step it arrived: no hold
		assert_int(cs.keyframes_applied).is_equal(1)
		assert_int(cs.keyframes.count).is_greater(2)
		assert_bool(cs.keyframes.missing.is_empty()).is_true()
		assert_int(cs.held).is_equal(0)
	rig.step(60)
	assert_int(rig.total_malformed()).is_equal(0)
	for k: int in 2:
		assert_int(rig.clients[k].snapshots_ok).is_greater(50)
		assert_int(rig.session.peers()[k].keyframes_sent).is_equal(1)
		assert_int(rig.session.peers()[k].max_unreliable).is_less_equal(Protocol.MAX_UNRELIABLE_BYTES)


func test_roster_gap_request_gets_meta_then_roster_repair_without_team_detail() -> void:
	var rig: ServerRig = ServerRig.new(_world(), WorldTestKit.content())
	var cs: ClientSession = rig.add_client(0, 0)
	var _n: int = rig.join_all()
	rig.step(5)
	var before: int = rig.ch3[0].size()
	rig.endpoints[0].send(LocalTransport.CLIENT_CONN, Protocol.CH_CONTROL,
			RosterCodec.encode_request_keyframe(Protocol.KeyframeRequest.ROSTER_GAP), true)
	rig.step(3)
	var tail: PackedInt32Array = rig.ch3[0].slice(before)
	var kf: int = -1
	for j: int in tail.size():
		if tail[j] & 0xFF == Protocol.KEYFRAME:
			kf = j
	assert_int(kf).is_greater(0)
	assert_int(tail[kf] >> 8).is_equal(Protocol.KeyframeScope.ROSTER_REPAIR)
	assert_int(tail[kf - 1] & 0xFF).is_equal(Protocol.ENTITY_META)
	for j: int in range(kf + 1, tail.size()):
		assert_int(tail[j] & 0xFF).is_not_equal(Protocol.TEAM_DETAIL)
	assert_int(cs.keyframes_applied).is_equal(2)
	assert_int(rig.session.peers()[0].keyframes.sent_repair).is_equal(1)
	rig.step(30)
	assert_int(rig.total_malformed()).is_equal(0)


func test_ai_runs_only_inside_step_and_add_bot_forwards_to_the_driver() -> void:
	var w: SimWorld = _world()
	var spy: SpyDriver = SpyDriver.new()
	var rig: ServerRig = ServerRig.new(w, WorldTestKit.content(), spy)
	spy.budget = rig.session.budget
	assert_object(rig.session.ai()).is_same(spy)
	rig.session.add_bot(2, &"hard")                                  # R0 A-180: -> void
	assert_array(Array(spy.forwarded)).contains_exactly(["2:hard"])   # R0 A-181: the profile id, not a server tier
	assert_array(Array(spy.scheduled)).contains_exactly([22])
	assert_array(Array(rig.session.bot_slot)).contains_exactly([2])
	assert_array(Array(rig.session.bot_tier)).contains_exactly([2])
	rig.session.add_bot(3, &"impossible")                            # unknown difficulty: Log.error, no change
	rig.session.add_bot(ServerSession.SLOTS, &"easy")               # slot out of range: Log.error, no change
	assert_array(Array(spy.forwarded)).contains_exactly(["2:hard"])
	assert_array(Array(spy.scheduled)).contains_exactly([22])
	assert_array(Array(rig.session.bot_slot)).contains_exactly([2])
	assert_array(Array(rig.session.bot_tier)).contains_exactly([2])
	assert_array(Array(rig.session.match_slots())).contains_exactly([2])
	var cs: ClientSession = rig.add_client(0, 0)
	var t0: int = w.tick()
	var _n: int = rig.join_all()
	var _seq: int = cs.send_command(Command.possess(0, _darts(w, 0)[0]))
	rig.step(90)
	assert_int(spy.calls).is_equal(w.tick() - t0)
	assert_int(spy.events_seen).is_greater(0)
	assert_int(spy.outside).is_equal(0)
	assert_int(rig.session.possessed_of(0)).is_equal(_darts(w, 0)[0])
	assert_int(rig.session.epoch_of(0)).is_equal(1)


func test_phase_timings_are_exported_per_phase() -> void:
	var rig: ServerRig = ServerRig.new(_world(), WorldTestKit.content())
	var _a: ClientSession = rig.add_client(0, 0)
	rig.step(40)
	var b: TickBudget = rig.session.budget
	var ex: Dictionary = b.export()
	assert_int(int(ex["ticks"])).is_equal(40)
	var sum_last: int = 0
	for p: int in TickBudget.PHASE_COUNT:
		var row: Dictionary = ex[TickBudget.NAMES[p]]
		assert_int(int(row["p95_us"])).is_greater_equal(int(row["p50_us"]))
		assert_int(int(row["max_us"])).is_greater_equal(int(row["p95_us"]))
		sum_last += int(row["last_us"])
	var total: Dictionary = ex["total"]
	assert_int(int(total["last_us"])).is_greater_equal(sum_last)
	assert_int(int((ex["sim"] as Dictionary)["max_us"])).is_greater(0)
	assert_int(int(ex["row12_p95_us"])).is_greater(0)
	assert_str(b.line()).starts_with("TICK_BUDGET ticks=40 poll=")
	assert_int(b.current).is_equal(TickBudget.NONE)
	print(b.line())


func test_hello_with_another_version_or_without_a_free_seat_is_refused() -> void:
	var rig: ServerRig = ServerRig.new(_world(), WorldTestKit.content())
	var _a: ClientSession = rig.add_client(0, 0)
	var late: ClientSession = rig.add_client(1, 1, false)       # no seat for slot 1: MATCH_FULL
	var raw: LocalTransport = rig.server.connect_client()
	var got: Array[PackedByteArray] = []
	var _c: int = raw.packet.connect(func(_conn: int, _ch: int, b: PackedByteArray) -> void: got.append(b))
	var hello: PackedByteArray = SessionCodec.encode_hello(ServerRig.zero_hash(), PackedByteArray([1]), 0,
			Protocol.Platform.LINUX, Protocol.WireInputClass.POINTER, Protocol.Role.PLAYER)
	hello.encode_u16(1, Protocol.PROTOCOL_VERSION + 1)
	raw.send(LocalTransport.CLIENT_CONN, Protocol.CH_CONTROL, hello, true)
	for _i: int in 20:
		rig.step()
		raw.poll()
	assert_int(late.state).is_equal(ClientSession.State.ENDED)
	assert_int(late.refuse_reason).is_equal(Protocol.RefuseReason.MATCH_FULL)
	assert_int(got.size()).is_greater(0)
	assert_int(got[0][0]).is_equal(Protocol.REFUSE)
	assert_int(got[0][1]).is_equal(Protocol.RefuseReason.VERSION)
	assert_int(rig.session.refused).is_equal(2)
	assert_int(rig.clients[0].state).is_equal(ClientSession.State.PLAYING)


func test_a_recording_gets_the_ticks_straight_line_shots() -> void:
	var w: SimWorld = _world()
	var rig: ServerRig = ServerRig.new(w, WorldTestKit.content())
	var writer: ReplayWriter = ReplayWriter.new()
	var header: ReplayHeader = ReplayHeader.new()
	header.map_id = "tiny_test"
	header.add_player(0, 0, 0, 0, 0, PackedByteArray([1]), "a")
	assert_int(writer.open_memory(header)).is_equal(OK)
	rig.session.replay = writer
	var _a: ClientSession = rig.add_client(0, 0)
	var _n: int = rig.join_all()
	var dart: int = _darts(w, 0)[0]
	var fired: int = 0
	for t: int in 30:
		if t % 5 == 0:
			var p: Vector3 = w.view().pos(dart)
			var v: Vector3 = w.view().vel(dart) - w.view().basis(dart).z * 400.0
			var id: int = WorldTestKit.projectile(w, &"slug_light", p, v, 0, 2.0)
			w.projectiles().shooter[w.projectiles().index_of(id)] = dart
			fired += 1
		rig.step()
	var file: PackedByteArray = writer.finish(PackedByteArray([1]), w.tick())
	var r: ReplayReader = ReplayReader.new(WorldTestKit.content().rules.gravity, 30)
	r.decoder.barrel_def = NetDefs.new(WorldTestKit.content()).held_def      # the def-gated byte of barrel and dome defs (NET-66): the reader has no defs of its own
	assert_int(r.open_bytes(file)).is_equal(ReplayFormat.Status.OK)
	var shots: int = 0
	var ft: int = r.next_frame()
	while ft != ReplayReader.NO_FRAME:
		if ft == ReplayFormat.FrameType.PROJECTILES:
			shots += r.shots.count
		ft = r.next_frame()
	assert_int(shots).is_equal(fired)
