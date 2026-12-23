extends GdUnitTestSuite
## NET-23, the server -> client half of test_fuzz_server.gd (its sweep list is checked there): NetFuzz.MUTATIONS per message id
## through the id's decoder and ClientSession.receive, ticking the session and reading NetSimView over whatever roster the
## packets leave behind. Zero engine / script errors, a rejected packet writes nothing, no packet slower than STALL_MS.
## timing: runaway guards only (R0 B.17 A-97)

const CLIENT_TICK_EVERY: int = 256
const VIEW_EVERY: int = 1024
const STALL_MS: int = 500

var _log: FuzzLog
var _seeds: FuzzSeeds
var _content: ContentSet
var _terrain: Terrain
var _link: LinkRig
var _worst_us: int = 0


func before_test() -> void:
	_seeds = FuzzSeeds.new()
	_content = WorldTestKit.content()
	_terrain = WorldTestKit.world().terrain()
	_worst_us = 0
	_log = FuzzLog.install()


func after_test() -> void:
	_log.uninstall()


func _clean(id: int, i: int, b: PackedByteArray) -> bool:
	if _log.errors == 0:
		return true
	fail("id 0x%02x mutation %d raised: %s\npacket %s" % [id, i, _log.first, b.hex_encode()])
	return false


## A session over a recording stub transport, holding the seed scene (WELCOME, roster, one KEYFRAME).
func _client() -> ClientSession:
	_link = LinkRig.new()
	var cs: ClientSession = ClientSession.new(_link, 2)
	cs.configure(_content, _terrain)
	cs.decoder.barrel_def[SnapRig.DEF_STRUCTURE] = 1       # the seed scene's def tables (FuzzSeeds._new_decoder)
	cs.receive(Protocol.CH_CONTROL, FuzzPackets.welcome())
	cs.mark_loaded(LinkRig.hash32(9))
	for b: PackedByteArray in _seeds.seeds(Protocol.ENTITY_META):
		cs.receive(Protocol.CH_EVENTS, b)
	cs.receive(Protocol.CH_EVENTS, _seeds.seeds(Protocol.KEYFRAME)[0])
	assert(cs.keyframes_applied == 1)
	return cs


## Every SimView read a presentation layer makes, over whatever roster the packets left behind.
func _read_view(v: NetSimView) -> void:
	v.sample(float(v.decoder.store.newest_tick))
	var ids: PackedInt32Array = v.ships()
	ids.append_array(v.structures())
	ids.append_array(v.wrecks())
	for i: int in Roster.CAPACITY:
		if v.live(i):                            # entries whose def no list accepts are read too
			var _l: bool = ids.push_back(v.id_at(i))
	for k: int in ids.size():
		var id: int = ids[k]
		var _a: Vector3 = v.pos(id) + v.vel(id) + v.service_progress(id)
		var _b: Basis = v.basis(id)
		var _c: float = v.hp01(id) + v.shield01(id) + v.wreck_ore(id) + v.barrel_elevation(id) + v.radius(id) + v.fuel01(id)
		var _d: int = v.flags(id) + v.link(id) + v.team(id) + v.owner(id) + v.def_id(id) + v.def_kind(id) + v.possessor(id) \
				+ v.nearest_friendly_pad(id) + v.ai_tag(id) + v.dock_state(id)
		var _e: bool = v.unknown(id) or v.visible_to(1, id)
		var head: OrderSpec = v.order_head(id)               # NET-39's TEAM_DETAIL accessors, keyed by entity
		var pending: OrderSpec = v.pending_order(id)
		var _f: bool = head != null or pending != null
		var _g: int = v.order_issuer(id) + v.pad_occupant(id)
		var queues: PackedInt32Array = v.pad_queue(id)
		queues.append_array(v.production_queue(id))
		var _h: float = v.production_progress01(id) + v.supply01(id)
	for slot: int in range(-1, 9):
		var _i: Vector2i = v.player_score(slot)
		var _j: PlayerStateView = v.player_state(slot)
		var _k: int = v.auto_replenish_target(slot, SnapRig.DEF_SHIP)
	for team: int in range(-1, 3):
		var _l: TeamStateView = v.team_state(team)
	for node: int in [-1, 0, 1, 2, 1023, 1024]:
		var _m: int = v.field_remaining(node)
	var pos: PackedVector3Array = PackedVector3Array()
	var rot: PackedVector4Array = PackedVector4Array()
	var _r: int = pos.resize(ids.size()) | rot.resize(ids.size())
	var _n: int = v.read_poses(ids, pos, rot)
	var _p: PackedInt32Array = v.projectiles_near(Vector3.ZERO, 1e9, 0xFF)


func _sweep_client(id: int) -> void:
	var from: Array[PackedByteArray] = _seeds.seeds(id)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 2300 + id
	var channel: int = Protocol.channel_of(id)
	var cs: ClientSession = _client()
	assert_int(cs.keyframes_applied).is_equal(1)          # the world messages land on a session that holds state
	var counts: PackedInt32Array = PackedInt32Array([0, 0])
	for i: int in NetFuzz.MUTATIONS:
		var b: PackedByteArray = FuzzSeeds.next(rng, id, from, i)
		var t0: int = Time.get_ticks_usec()
		var st: int = _seeds.decode(id, b)
		if st == FuzzSeeds.DIRTY:
			fail("id 0x%02x mutation %d rejected but wrote: %s" % [id, i, b.hex_encode()])
			return
		counts[0 if st == FuzzSeeds.ACCEPTED else 1] += 1
		# WELCOME and REFUSE are read once per connection: put the session back where it takes them.
		if id == Protocol.WELCOME or id == Protocol.REFUSE:
			cs.state = ClientSession.State.CONNECTING
		elif cs.state == ClientSession.State.ENDED:
			cs.state = ClientSession.State.LOADING
		cs.receive(channel if i % 16 != 0 else rng.randi_range(-1, Protocol.CHANNEL_COUNT), b)
		_worst_us = maxi(_worst_us, Time.get_ticks_usec() - t0)
		if i % CLIENT_TICK_EVERY == CLIENT_TICK_EVERY - 1:
			cs.tick()
			_link.sent.clear()
			_link.sent_channels.clear()
		if i % VIEW_EVERY == VIEW_EVERY - 1:
			_read_view(cs.view())
		if i % 8192 == 8191:
			cs = _client()
		if not _clean(id, i, b):
			return
	print("FUZZ id=0x%02x n=%d decoded=%d rejected=%d worst_us=%d" % [id, NetFuzz.MUTATIONS, counts[0], counts[1], _worst_us])
	assert_bool(FuzzSeeds.NO_DECODER.has(id) or counts[0] > 0).override_failure_message("id 0x%02x never decoded" % id).is_true()
	assert_int(_worst_us).is_less(STALL_MS * 1000)


## A tag that is not UTF-8 is refused whole, and an entry whose def no table holds is readable (both found by the sweeps).
func test_hostile_entity_meta_is_refused_or_harmless() -> void:
	var roster: Roster = Roster.new()
	var _a: bool = roster.add(1, 1, SnapRig.DEF_SHIP, 0, 0, "ab")
	var out: Array[PackedByteArray] = []
	var _n: int = RosterCodec.encode_meta(roster, PackedInt32Array([1]), out)
	var bad: PackedByteArray = out[0].duplicate()
	bad[bad.size() - 1] = 0xFF
	assert_int(RosterCodec.decode_meta(bad, Roster.new(), PackedInt32Array())).is_equal(-1)
	var cs: ClientSession = _client()
	var v: NetSimView = cs.view()
	v.sample(float(v.decoder.store.newest_tick))
	var i: int = 0
	while i < Roster.CAPACITY - 1 and not v.live(i):
		i += 1
	assert_bool(v.live(i)).is_true()
	var _b: bool = v.roster.add(i, v.roster.generation_of(i), 0xFFFF, 0, 0)
	_read_view(v)
	assert_float(v.barrel_elevation(v.id_at(i))).is_equal(0.0)
	_clean(0x88, 0, bad)


## A message the session does not consume is counted in `dropped`. One that stops being dropped has gained a decoder.
func test_ids_listed_without_a_decoder_are_dropped_by_the_client() -> void:
	var cs: ClientSession = _client()
	for id: int in FuzzSeeds.NO_DECODER:
		if Protocol.is_client_to_server(id):
			continue
		var dropped: int = cs.dropped
		cs.receive(Protocol.channel_of(id), _seeds.seeds(id)[0])
		assert_int(cs.dropped).override_failure_message(
				"id 0x%02x is consumed now: give it seeds and a decode arm in FuzzSeeds" % id).is_equal(dropped + 1)


func test_fuzz_every_server_to_client_id(id: int, test_parameters := [
		[Protocol.WELCOME], [Protocol.REFUSE], [Protocol.MATCH_STATE], [Protocol.COMMAND_RESULT], [Protocol.SNAPSHOT],
		[Protocol.TEAM_STATE], [Protocol.KEYFRAME], [Protocol.EVENTS], [Protocol.ENTITY_META], [Protocol.POSSESS_ACK],
		[Protocol.RELEASED], [Protocol.PONG], [Protocol.CHAT_RELAY], [Protocol.PLAYER_STATUS], [Protocol.MATCH_END],
		[Protocol.PROJECTILE_BATCH], [Protocol.ROSTER_REMOVE], [Protocol.ADMIN_NOTICE], [Protocol.TEAM_DETAIL],
		[Protocol.LOBBY_STATE]]) -> void:
	_sweep_client(id)
