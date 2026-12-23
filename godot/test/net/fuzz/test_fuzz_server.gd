extends GdUnitTestSuite
## NET-23 (04 s11.4, s15.2; net N5): NetFuzz.MUTATIONS (100,000) mutated and random packets per message id of
## Protocol.CATALOGUE, each fed to the id's decoder and to the real entry path: ClientLink.on_packet -> ServerIngress for
## client -> server ids, ClientSession.receive for server -> client ids. Asserted: zero engine / script errors (FuzzLog),
## a rejected packet writes nothing, the sim's serialised state is unchanged, no packet takes longer than STALL_MS, and a
## garbage flood is kicked at the strike limit. Mutations are seeded (the id), so a failure reproduces.
## CI picks this directory up through its test_*.gd siblings (gdunit_shard.sh selects no top-level file of another name).
## timing: runaway guards only (R0 B.17 A-97)

const PUMP_EVERY: int = 8
const STALL_MS: int = 500             ## one packet through decoder + entry path (CI runner jitter included)

var _log: FuzzLog
var _seeds: FuzzSeeds
var _worst_us: int = 0


func before_test() -> void:
	_seeds = FuzzSeeds.new()
	_worst_us = 0
	_log = FuzzLog.install()


func after_test() -> void:
	_log.uninstall()


func _clean(id: int, i: int, b: PackedByteArray) -> bool:
	if _log.errors == 0:
		return true
	fail("id 0x%02x mutation %d raised: %s\npacket %s" % [id, i, _log.first, b.hex_encode()])
	return false


func _time(from_us: int) -> void:
	_worst_us = maxi(_worst_us, Time.get_ticks_usec() - from_us)


func test_the_log_sees_errors() -> void:
	var probe: PackedByteArray = PackedByteArray([1])
	var _s: PackedByteArray = probe.slice(0, 1)
	push_warning("fuzz_test: probe warning")
	assert_int(_log.warnings).is_equal(1)
	assert_int(_log.errors).is_equal(0)


func test_every_catalogue_id_has_seeds_and_a_decoder_or_is_listed_without_one() -> void:
	for row: int in Protocol.message_count():
		var id: int = Protocol.CATALOGUE[row * Protocol.CATALOGUE_STRIDE]
		var from: Array[PackedByteArray] = _seeds.seeds(id)
		assert_array(from).override_failure_message("id 0x%02x has no seed" % id).is_not_empty()
		var accepted: int = 0
		for b: PackedByteArray in from:
			assert_int(b.size()).override_failure_message("id 0x%02x empty seed" % id).is_greater(0)
			assert_int(b[0]).is_equal(id)
			accepted += 1 if _seeds.decode(id, b) == FuzzSeeds.ACCEPTED else 0
		var listed: bool = FuzzSeeds.NO_DECODER.has(id) or FuzzSeeds.INGRESS_ONLY.has(id)
		assert_bool(accepted > 0).override_failure_message(
				"id 0x%02x: %d seeds accepted; give FuzzSeeds valid seeds and a decode arm, or list it" % [id, accepted]) \
				.is_equal(not listed)
	_clean(0, 0, PackedByteArray())


## Every parser of outside bytes in net/ and server/ is one this harness (or the named test) drives.
func test_every_parser_in_the_sources_is_covered() -> void:
	var covered: PackedStringArray = [
		# by message id (FuzzSeeds.decode / ClientLink / ClientSession)
		"hello_msg.decode", "command_codec.decode_payload", "command_codec.decode_message", "input_codec.validate",
		"input_buffer.submit", "snapshot_decoder.decode", "keyframe_codec.decode", "event_codec.decode",
		"projectile_batch.decode", "team_state_codec.decode", "session_codec.decode_pong",
		"session_codec.decode_match_state", "session_codec.decode_refuse", "session_codec.decode_match_end_head",
		"session_codec.decode_welcome", "possess_codec.decode_ack", "possess_codec.decode_released",
		"possess_codec.decode_result", "roster_codec.decode_meta", "roster_codec.decode_remove", "client_link.on_packet",
		"client_session.receive", "roster_sync.on_meta", "roster_sync.on_remove",
		# the HELLO's JoinToken (test_fuzz_join_token)
		"join_token.decode",
		# inside INPUT / SNAPSHOT
		"pilot_wire.from_wire",
		# test_ws_transport.test_fuzz_feed_frame_never_throws (100,000)
		"transport_ws.feed_frame",
		# test_fuzz_replay.gd
		"replay_header.parse", "replay_reader.open_bytes", "replay_reader.open_raw", "replay_redactor.redact_raw",
		"replay_format.gunzip",
	]
	var rx: RegEx = RegEx.create_from_string(
			"(?m)^(?:static )?func ((?:decode|parse|validate|receive|submit|open|redact)\\w*|from_wire|feed_frame|gunzip|" \
			+ "on_packet|on_meta|on_remove)\\([^)]*PackedByteArray")
	var found: PackedStringArray = []
	_scan("res://src/net", rx, found)
	_scan("res://src/server", rx, found)
	assert_int(found.size()).is_greater(20)
	for f: String in found:
		assert_bool(covered.has(f)).override_failure_message("%s parses bytes and has no fuzz: add it to NET-23" % f).is_true()


func _scan(dir: String, rx: RegEx, out: PackedStringArray) -> void:
	for d: String in DirAccess.get_directories_at(dir):
		_scan(dir + "/" + d, rx, out)
	for f: String in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			for m: RegExMatch in rx.search_all(FileAccess.get_file_as_string(dir + "/" + f)):
				var _a: bool = out.push_back(f.get_basename() + "." + m.get_string(1))


## NET-27's token: 100,000 mutations through the verifier, and as many re-signed ones so the field parser and the checks
## behind the MAC see hostile values. Only script errors count for those: JoinToken.decode takes a name that is not UTF-8
## from a key holder and the engine logs it (server lane).
func test_fuzz_join_token() -> void:
	var keys: JoinKeys = JoinKeys.parse("11".repeat(JoinKeys.MIN_KEY_BYTES), "")
	var t: JoinToken = JoinToken.new()
	t.content_hash16 = PackedByteArray([1, 2])
	t.issued_at = 1000
	t.expires_at = 1000 + JoinToken.LIFETIME_S
	for field: PackedByteArray in [t.match_id, t.user_id, t.nonce]:
		var _r: int = field.resize(JoinToken.FIELD_BYTES)
	t.match_id.fill(1)
	t.user_id.fill(2)
	t.nonce.fill(3)
	t.display_name = "Ace"
	var good: PackedByteArray = t.encode(keys.current)
	var verifier: JoinTokenVerifier = JoinTokenVerifier.new(keys, t.match_id)
	assert_int(verifier.check(good, 1000)).is_equal(JoinTokenVerifier.Outcome.OK)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 2327
	var from: Array[PackedByteArray] = [good]
	var accepted: int = 0
	for i: int in NetFuzz.MUTATIONS:
		var b: PackedByteArray = FuzzSeeds.next(rng, good[0], from, i)
		accepted += 1 if verifier.check(b, 1000) == JoinTokenVerifier.Outcome.OK and b != good else 0
	assert_int(accepted).is_equal(0)
	_clean(Protocol.HELLO, 0, good)
	var parsed: int = 0
	for i: int in NetFuzz.MUTATIONS:
		var body: PackedByteArray = FuzzSeeds.next(rng, good[0], from, i).slice(0, JoinToken.BODY_BYTES)
		var _n: int = body.resize(JoinToken.BODY_BYTES)
		body.append_array(JoinToken.mac(keys.current, body))
		parsed += 1 if verifier.check(body, 1000) != JoinTokenVerifier.Outcome.MALFORMED else 0
	assert_int(parsed).is_greater(0)
	assert_int(_log.script_errors).override_failure_message(_log.first).is_equal(0)


func _server_rig() -> ServerRig:
	var w: SimWorld = WorldTestKit.world()
	var _c0: int = WorldTestKit.spawn(w, &"core", 0, 0, WorldTestKit.at(0.0, 0.0))
	var _c1: int = WorldTestKit.spawn(w, &"core", 1, 1, WorldTestKit.at(0.0, 600.0))
	var _d: int = WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(400.0, 100.0), Vector3(0.0, 60.0, 0.0))
	var rig: ServerRig = ServerRig.new(w, WorldTestKit.content())
	var _cs: ClientSession = rig.add_client(0, 0)
	var _steps: int = rig.join_all()
	return rig


## Lifts the rate and strike limits so every packet reaches the parser (the limits have their own test below).
func _open(link: ClientLink) -> void:
	var lim: LinkLimits = LinkLimits.new()
	lim.packets_per_s = 1e12
	lim.packet_burst = 1e12
	lim.bytes_per_s = 1e12
	lim.byte_burst = 1e12
	lim.command_per_s = 1e12
	lim.command_burst = 1e12
	lim.chat_per_s = 1e12
	lim.chat_burst = 1e12
	lim.ping_per_s = 1e12
	lim.ping_burst = 1e12
	lim.keyframe_interval_ms = 1
	lim.strike_limit = 1 << 30
	lim.strike_window_ms = 1
	var fresh: ClientLink = ClientLink.new(link.conn, link.transport, lim, 0)
	link.limits = lim
	link._packets = fresh._packets
	link._bytes = fresh._bytes
	link._commands = fresh._commands
	link._chat = fresh._chat
	link._pings = fresh._pings
	link._keyframes = fresh._keyframes


## The state a link must be in for `id` to reach its handler.
func _arm(link: ClientLink, id: int) -> void:
	link.state = ClientLink.State.PLAYING
	if id == Protocol.HELLO:
		link.state = ClientLink.State.PRE_HELLO
		link.hello = null
	elif id == Protocol.LOADED:
		link.state = ClientLink.State.LOADING
	link.last_seq = -1


## 100,000 packets of one client -> server id through decoder, ClientLink and ServerIngress of a live match; the sim is
## never stepped, so any change to its serialised state is a packet that reached it. A COMMAND that decodes is a legal
## command (`test_decodable_commands...` covers those): only the rejected ones are sent here. A well-formed LEAVE is a legal
## request too (NET-19: the seat leaves in the sim), so it is withheld here and sent by `test_only_a_well_formed_leave_leaves`.
func _sweep_server(id: int) -> void:
	var rig: ServerRig = _server_rig()
	var s: ServerSession = rig.session
	var p: ServerPeer = s.peers()[0]
	_open(p.link)
	var world_before: PackedByteArray = rig.world.serialize()
	var from: Array[PackedByteArray] = _seeds.seeds(id)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 2300 + id
	var channel: int = Protocol.channel_of(id)
	var counts: PackedInt32Array = PackedInt32Array([0, 0, 0])        # accepted, rejected, queued by the link
	var handshake: bool = id == Protocol.HELLO or id == Protocol.LOADED    # pumped at once: the next arm resets it
	var played: int = 0                                                    # handshakes the ServerIngress completed
	for i: int in NetFuzz.MUTATIONS:
		var b: PackedByteArray = FuzzSeeds.next(rng, id, from, i)
		var t0: int = Time.get_ticks_usec()
		var st: int = _seeds.decode(id, b)
		if st == FuzzSeeds.DIRTY:
			fail("id 0x%02x mutation %d rejected but wrote: %s" % [id, i, b.hex_encode()])
			return
		counts[0 if st == FuzzSeeds.ACCEPTED else 1] += 1
		var queued: bool = false
		var leave: bool = b.size() == ServerIngress.LEAVE_BYTES and b[0] == Protocol.LEAVE
		if not leave and (id != Protocol.COMMAND or st != FuzzSeeds.ACCEPTED):
			_arm(p.link, id)
			var ch: int = channel if i % 16 != 0 else rng.randi_range(-1, Protocol.CHANNEL_COUNT)
			queued = p.link.on_packet(ch, b, i) == ClientLink.Verdict.QUEUED
			counts[2] += 1 if queued else 0
		if (queued and handshake) or i % PUMP_EVERY == PUMP_EVERY - 1:
			if id == Protocol.HELLO:
				s.seat_key[0] = 0                      # the peer's own seat is free for its HELLO
			ServerIngress.pump_link(s, p, i, rig.world.tick())
			ServerIngress.pump_inputs(s, p, rig.world.tick() + 1, i)
			if queued and handshake:
				played += 1 if p.link.state == ClientLink.State.LOADING or p.link.state == ClientLink.State.PLAYING else 0
			if id == Protocol.HELLO:
				p.link.hello = null
				s.seat_key[0] = p.key
		if i % 512 == 511:
			rig.clock.advance_tick()
			rig.endpoints[0].poll()
		_time(t0)
		if not _clean(id, i, b):
			return
	print("FUZZ id=0x%02x n=%d decoded=%d rejected=%d queued=%d worst_us=%d" % [id, NetFuzz.MUTATIONS, counts[0], counts[1],
			counts[2], _worst_us])
	assert_int(counts[0] + counts[1]).is_equal(NetFuzz.MUTATIONS)
	assert_int(counts[2]).override_failure_message("id 0x%02x never passed the gate" % id).is_greater(0)
	if handshake:
		assert_int(played).override_failure_message("id 0x%02x never completed its handshake step" % id).is_greater(0)
	if id != Protocol.COMMAND:
		assert_bool(FuzzSeeds.NO_DECODER.has(id) or FuzzSeeds.INGRESS_ONLY.has(id) or counts[0] > 0).is_true()
	assert_bool(rig.world.serialize() == world_before).override_failure_message("id 0x%02x touched the sim" % id).is_true()
	assert_int(_worst_us).is_less(STALL_MS * 1000)


func test_only_a_well_formed_leave_leaves() -> void:
	var rig: ServerRig = _server_rig()
	var p: ServerPeer = rig.session.peers()[0]
	var good: PackedByteArray = _seeds.seeds(Protocol.LEAVE)[0]
	var longer: PackedByteArray = good.duplicate()
	var _a: bool = longer.push_back(0)
	for b: PackedByteArray in [longer, good]:
		var _v: int = p.link.on_packet(Protocol.channel_of(Protocol.LEAVE), b, 1)
		ServerIngress.pump_link(rig.session, p, 1, rig.world.tick())
		assert_bool(p.link.is_closed()).is_equal(b == good)
	_clean(Protocol.LEAVE, 0, good)


func test_fuzz_hello() -> void:
	_sweep_server(Protocol.HELLO)


func test_fuzz_loaded() -> void:
	_sweep_server(Protocol.LOADED)


func test_fuzz_command() -> void:
	_sweep_server(Protocol.COMMAND)


func test_fuzz_input() -> void:
	_sweep_server(Protocol.INPUT)


func test_fuzz_snapshot_ack() -> void:
	_sweep_server(Protocol.SNAPSHOT_ACK)


func test_fuzz_ping() -> void:
	_sweep_server(Protocol.PING)


func test_fuzz_chat() -> void:
	_sweep_server(Protocol.CHAT)


func test_fuzz_quick_ping() -> void:
	_sweep_server(Protocol.QUICK_PING)


func test_fuzz_interest_hint() -> void:
	_sweep_server(Protocol.INTEREST_HINT)


func test_fuzz_leave() -> void:
	_sweep_server(Protocol.LEAVE)


func test_fuzz_request_keyframe() -> void:
	_sweep_server(Protocol.REQUEST_KEYFRAME)


func test_fuzz_spectate_follow() -> void:
	_sweep_server(Protocol.SPECTATE_FOLLOW)


func test_fuzz_doctrine_pick() -> void:
	_sweep_server(Protocol.DOCTRINE_PICK)


## Mutations that still decode are legal wire commands with hostile values: the ProtocolValidator and the sim take them.
func test_decodable_commands_with_hostile_values_never_error() -> void:
	var rig: ServerRig = _server_rig()
	var s: ServerSession = rig.session
	var p: ServerPeer = s.peers()[0]
	_open(p.link)
	var from: Array[PackedByteArray] = _seeds.commands()
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 2399
	var sent: int = 0
	var i: int = 0
	while sent < NetFuzz.MUTATIONS:
		var b: PackedByteArray = FuzzSeeds.next(rng, Protocol.COMMAND, from, i)
		i += 1
		if CommandCodec.decode_message(b) == null:
			continue
		sent += 1
		_arm(p.link, Protocol.COMMAND)
		var _v: int = p.link.on_packet(Protocol.CH_CONTROL, b, i)
		ServerIngress.pump_link(s, p, i, rig.world.tick())
		if sent % 512 == 0:
			rig.step()
			_arm(p.link, Protocol.COMMAND)
		if not _clean(Protocol.COMMAND, i, b):
			return
	print("FUZZ decodable_commands=%d applied=%d rejected=%d" % [sent, s.commands_applied, s.commands_rejected])
	assert_int(s.commands_applied + s.commands_rejected).is_greater(sent / 2)


## Default limits (04 s11.4): a flood of garbage costs at most `strike_limit` strikes, then the link is closed and deaf.
func test_garbage_flood_is_kicked_at_the_strike_limit() -> void:
	var link: ClientLink = LinkRig.loading_link()
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 7
	for i: int in NetFuzz.MUTATIONS:
		var id: int = rng.randi() & 0xFF
		var b: PackedByteArray = PackedByteArray([id, rng.randi() & 0xFF])
		var _v: int = link.on_packet(rng.randi_range(0, 3), b, i)
		if i % 100 == 0:
			link.update(i)
	assert_int(link.strikes).is_less_equal(link.limits.strike_limit)
	assert_int(link.state).is_greater_equal(ClientLink.State.CLOSING)
	assert_int(link.on_packet(Protocol.CH_CONTROL, LinkRig.command(1), 200000)).is_equal(ClientLink.Verdict.DROPPED_STATE)
	_clean(0, 0, PackedByteArray())


## The sweeps above name their ids one by one; this pins the two lists to the catalogue.
func test_the_sweeps_name_every_catalogue_id() -> void:
	var src: String = FileAccess.get_file_as_string("res://test/net/fuzz/fuzz_test.gd") \
			+ FileAccess.get_file_as_string("res://test/net/fuzz/test_fuzz_client.gd")
	for row: int in Protocol.message_count():
		var id: int = Protocol.CATALOGUE[row * Protocol.CATALOGUE_STRIDE]
		var n: String = Protocol.NAMES[row]
		var want: String = "_sweep_server(Protocol.%s)" % n if Protocol.is_client_to_server(id) else "[Protocol.%s]" % n
		assert_bool(src.contains(want)).override_failure_message("no sweep for %s: add one" % n).is_true()
