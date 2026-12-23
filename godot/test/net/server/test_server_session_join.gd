extends GdUnitTestSuite
## NET-15 round 2 (S4, R0 B.19 A-101): a late joiner whose interest is anchored before its first C tick (a Tactical
## INTEREST_HINT sent while LOADING, i.e. pumped before LOADED, on the cell of a Dart another player possesses) while bombs
## spawn and expire around that Dart. At every join phase 0-14 of the 15-tick C schedule its channel 3 starts exactly
## ENTITY_META (only), KEYFRAME(ALL), TEAM_DETAIL(FULL), and only then EVENTS; POSSESSED for the Dart arrives once and
## its META once; the hint survives LOADED; and after the join the server's per-peer Roster, the InterestClient roster
## and the client's roster hold the same indices on every checked tick (no stale projectile entry), zero MALFORMED.

const PHASES: int = 15
const AFTER_JOIN: int = 30
const BOMB_EVERY: int = 3


static func _world() -> SimWorld:
	var w: SimWorld = WorldTestKit.world()
	var _c0: int = WorldTestKit.spawn(w, &"core", 0, 0, WorldTestKit.at(0.0, 0.0))
	var _c1: int = WorldTestKit.spawn(w, &"core", 1, 1, WorldTestKit.at(0.0, 600.0))
	for k: int in 4:
		var _d: int = WorldTestKit.spawn(w, &"dart", k & 1, k & 1, WorldTestKit.at(400.0 + 30.0 * k, 100.0 * k),
				Vector3(0.0, 40.0, 0.0))
	return w


static func _hint(cell: int) -> PackedByteArray:
	var b: PackedByteArray = PackedByteArray([Protocol.INTEREST_HINT, InterestClient.CameraTier.TACTICAL, 0, 0, 0, 0, 0, 0])
	b.encode_u16(2, cell)
	b.encode_u16(4, 400)
	b.encode_u16(6, 600)
	return b


## A short-lived bomb dropped by `dart` (a replicated projectile entity: roster join, then DEATH removal).
static func _bomb(w: SimWorld, dart: int) -> void:
	var id: int = WorldTestKit.projectile(w, &"bomb", w.view().pos(dart) - w.view().pos(dart).normalized() * 5.0,
			w.view().vel(dart), 0, 0.3)
	var ps: ProjectileStore = w.projectiles()
	var i: int = ps.index_of(id)
	ps.kind[i] = ProjectileStore.BOMB
	ps.shooter[i] = dart
	ps.owner[i] = 0


func test_a_late_anchored_joiner_gets_meta_keyframe_team_detail_first_at_every_join_phase() -> void:
	for off: int in PHASES:
		_join_at(off)


func _join_at(off: int) -> void:
	var w: SimWorld = _world()
	var rig: ServerRig = ServerRig.new(w, WorldTestKit.content())
	var c0: ClientSession = rig.add_client(0, 0)
	var _j: int = rig.join_all()
	var dart: int = 0
	for id: int in w.view().ships():
		if w.view().owner(id) == 0 and dart == 0:
			dart = id
	var _seq: int = c0.send_command(Command.possess(0, dart))
	rig.step(4)
	assert_int(rig.session.possessed_of(0)).is_equal(dart)
	for _i: int in off:
		_bomb(w, dart)
		rig.step()
	var cell: int = Codec.pos_cell(Codec.quantize_pos(w.view().pos(dart)))
	var late: ClientSession = rig.add_client(2, 0)
	rig.load_at[1] = rig.steps + 6                     # LOADING for a few ticks: the hint is pumped before LOADED
	while late.state != ClientSession.State.LOADING and rig.steps < rig.load_at[1] - 3:
		rig.step()
	assert_int(late.state).is_equal(ClientSession.State.LOADING)
	rig.endpoints[1].send(LocalTransport.CLIENT_CONN, Protocol.CH_CONTROL, _hint(cell), true)
	var after: int = -1
	var t: int = 0
	while after < AFTER_JOIN and t < 80:
		if t % BOMB_EVERY == 0:
			_bomb(w, dart)
		rig.step()
		t += 1
		if after >= 0 or late.keyframes_applied > 0:
			after += 1
			_assert_rosters(rig, late, off)
	var msg: String = "join phase %d" % off
	assert_int(after).override_failure_message(msg).is_equal(AFTER_JOIN)
	var ids: PackedInt32Array = rig.ch3_ids(1)
	var kf: int = ids.find(Protocol.KEYFRAME)
	assert_int(kf).override_failure_message(msg).is_greater(0)
	for j: int in kf:
		assert_int(ids[j]).override_failure_message("%s: %s" % [msg, str(ids)]).is_equal(Protocol.ENTITY_META)
	assert_int(rig.ch3[1][kf] >> 8).is_equal(Protocol.KeyframeScope.ALL)
	assert_int(ids[kf + 1]).override_failure_message(msg).is_equal(Protocol.TEAM_DETAIL)
	assert_int(rig.ch3[1][kf + 1] >> 8).is_equal(Protocol.TEAM_DETAIL_FULL)
	var di: int = EntityId.slot(dart)
	assert_int(rig.meta_count[1][di]).override_failure_message(msg).is_equal(1)
	assert_int(rig.possessed_count[1][di]).override_failure_message(msg).is_equal(1)
	for i: int in Roster.ENTITY_SLOTS:
		assert_int(rig.meta_count[1][i]).override_failure_message("%s index %d" % [msg, i]).is_less_equal(1)
	var p: ServerPeer = rig.session.peer_of_slot(2)
	assert_int(p.interest.camera_tier).is_equal(InterestClient.CameraTier.TACTICAL)
	assert_int(p.interest.focus_cell).is_equal(cell)
	assert_int(late.view().possessor(dart)).override_failure_message(msg).is_equal(0)
	assert_int(rig.total_malformed()).override_failure_message(msg).is_equal(0)
	assert_int(late.keyframes_applied).is_equal(1)


## Server peer roster == InterestClient roster == the client's roster, index by index (entity and projectile blocks).
func _assert_rosters(rig: ServerRig, late: ClientSession, off: int) -> void:
	var p: ServerPeer = rig.session.peer_of_slot(2)
	var cr: Roster = late.roster_sync.roster
	for i: int in Roster.CAPACITY:
		var held: bool = p.roster.has(i)
		if held != p.interest.in_roster(i) or held != cr.has(i):
			assert_bool(false).override_failure_message("join phase %d index %d: peer %s interest %s client %s"
					% [off, i, held, p.interest.in_roster(i), cr.has(i)]).is_true()
			return
