extends GdUnitTestSuite
## NET-15 acceptance "runs the canonical scene with 8 LocalTransport clients" (ServerCanon: the 04 s4.5 counts on the
## perf_tick world, one ServerSession, 8 ClientSessions with an INTEREST_HINT each). Asserted: every client joins and
## plays, zero MALFORMED decodes, no unreliable packet over 1,200 B, every client gets a SNAPSHOT every tick, and the
## per-client payload stays under the 30 KB/s cap (01 s8.3, 04 s4.6). Measured bytes and the TickBudget line are printed.

const WINDOW: int = 150
const KBPS_CAP: float = 30.0


func test_the_canonical_scene_serves_8_local_clients_inside_the_byte_budget() -> void:
	var canon: ServerCanon = ServerCanon.new()
	assert_bool(canon.build()).is_true()
	var rig: ServerRig = canon.rig
	canon.step(30)
	var start: PackedInt64Array = canon.bytes_per_peer()
	var ok0: PackedInt32Array = PackedInt32Array()
	for cs: ClientSession in rig.clients:
		var _p: bool = ok0.push_back(cs.snapshots_ok)
	canon.step(WINDOW)
	var end: PackedInt64Array = canon.bytes_per_peer()
	var kbps: PackedFloat64Array = PackedFloat64Array()
	var worst_packet: int = 0
	var mean: float = 0.0
	for k: int in ServerCanon.CLIENTS:
		var p: ServerPeer = rig.session.peers()[k]
		assert_int(rig.clients[k].state).is_equal(ClientSession.State.PLAYING)
		assert_int(rig.clients[k].snapshots_ok - ok0[k]).is_greater_equal(WINDOW - 2)
		assert_int(p.keyframes_sent).is_greater_equal(1)
		assert_int(p.max_unreliable).is_less_equal(Protocol.MAX_UNRELIABLE_BYTES)
		worst_packet = maxi(worst_packet, p.max_unreliable)
		var _a: bool = kbps.push_back(float(end[k] - start[k]) * 30.0 / float(WINDOW) / 1000.0)
		assert_float(kbps[k]).is_less_equal(KBPS_CAP)
		mean += kbps[k] / float(ServerCanon.CLIENTS)
	assert_int(rig.total_malformed()).is_equal(0)
	assert_int(rig.session.feed.filler.frame.count).is_greater(ServerCanon.STRUCTURES + ServerCanon.SHIPS)
	var lo: float = INF
	var hi: float = 0.0
	for v: float in kbps:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	print("SERVER_CANONICAL rows=%d clients=%d ticks=%d kbps_min=%.2f kbps_mean=%.2f kbps_max=%.2f bytes_per_client_tick=%.0f max_packet=%d"
			% [rig.session.feed.filler.frame.count, ServerCanon.CLIENTS, WINDOW, lo, mean, hi, mean * 1000.0 / 30.0, worst_packet])
	print(rig.session.budget.line())
