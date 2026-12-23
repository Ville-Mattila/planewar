extends GdUnitTestSuite
## NET-09 acceptance: a scripted overload on a real LocalTransport link drops tier B to 10 Hz within 2 s, and it
## recovers after 5 s under budget. Real Interest and SnapshotCodec; the governor reads the link's TransportStats.
## The overload is filler on CH_EVENTS that pads each tick's sent bytes to 36 KB/s.

const HZ: int = 30
const OVERLOAD_AT: int = 3 * HZ
const OVERLOAD_END: int = 9 * HZ
const END: int = 16 * HZ
const OVERLOAD_PER_TICK: int = 1200

var _rig: InterestRig
var _server: LocalTransport
var _client: LocalTransport
var _conn: int
var _sent: int = 0


func before_test() -> void:
	_rig = InterestRig.new()
	_rig.build(1, Vector3i(10, 40, 100), Vector3i(6, 16, 40), 2, 33)
	_rig.snap.frame.visible_mask.fill(0xFF)
	_server = LocalTransport.new_server()
	_client = _server.connect_client()
	_conn = _client.server_conn_of()
	_sent = 0


func _send(channel: int, packets: Array[PackedByteArray]) -> int:
	var n: int = 0
	for p: PackedByteArray in packets:
		_server.send(_conn, channel, p, channel != Protocol.CH_SNAPSHOT)
		n += p.size()
	return n


## One server tick: governor knobs, Interest, roster messages, snapshot, filler, then the stats sample.
func _tick(g: RateGovernor, overload: bool) -> void:
	var cl: InterestClient = _rig.clients[0]
	g.apply(cl)
	_rig.step_scene()
	_rig.run_interest()
	var reliable: Array[PackedByteArray] = []
	_rig.roster_packets(0, reliable)
	var snapshots: Array[PackedByteArray] = []
	var _n: int = _rig.encode(0, snapshots)
	var bytes: int = _send(Protocol.CH_EVENTS, reliable) + _send(Protocol.CH_SNAPSHOT, snapshots)
	_rig.stores[0].ack(_rig.snap.tick)
	if overload and bytes < OVERLOAD_PER_TICK:
		var filler: PackedByteArray = PackedByteArray()
		var _r: int = filler.resize(OVERLOAD_PER_TICK - bytes)
		bytes += _send(Protocol.CH_EVENTS, [filler])
	_sent += bytes
	var _level: int = g.observe(_server, _conn)
	_server.clock.advance_tick()
	_server.poll()
	_client.poll()


func test_overload_drops_b_to_10_hz_and_recovers() -> void:
	var g: RateGovernor = RateGovernor.new()
	var cl: InterestClient = _rig.clients[0]
	var b_ticks: PackedByteArray = PackedByteArray()
	var reduced_at: int = -1
	var normal_at: int = -1
	var peak_bps: int = 0
	for t: int in END:
		_tick(g, t >= OVERLOAD_AT and t < OVERLOAD_END)
		var _b: bool = b_ticks.push_back(1 if cl.b_tick else 0)
		peak_bps = maxi(peak_bps, g.rate_bps())
		if t < OVERLOAD_AT:
			assert_int(g.level).is_equal(RateGovernor.Level.NORMAL)
		if reduced_at < 0 and g.level == RateGovernor.Level.REDUCED:
			reduced_at = t
		if reduced_at >= 0 and normal_at < 0 and g.level == RateGovernor.Level.NORMAL:
			normal_at = t
		if t == OVERLOAD_AT - 1:
			assert_int(g.rate_bps()).override_failure_message("base %d B/s" % g.rate_bps()).is_less(RateGovernor.RECOVER_BPS)
	print("GOVERNOR_LINK peak_Bps=%d reduced_after_ticks=%d normal_after_ticks=%d end_Bps=%d" % [
			peak_bps, reduced_at - OVERLOAD_AT, normal_at - OVERLOAD_END, g.rate_bps()])
	assert_int(reduced_at - OVERLOAD_AT).is_between(1, 2 * HZ)
	assert_int(b_ticks.slice(OVERLOAD_AT - HZ, OVERLOAD_AT).count(1)).is_equal(15)
	assert_int(b_ticks.slice(reduced_at + 1, reduced_at + 1 + HZ).count(1)).is_equal(10)
	assert_int(normal_at - OVERLOAD_END).is_between(4 * HZ, 5 * HZ)
	assert_int(b_ticks.slice(END - HZ, END).count(1)).is_equal(15)
	assert_int(g.peak_level).is_equal(RateGovernor.Level.REDUCED)
	assert_int(g.drops).is_equal(1)
	assert_int(g.bytes_total).is_equal(_sent)


func test_observe_reads_stats_once_and_accumulates() -> void:                      # G4
	var g: RateGovernor = RateGovernor.new()
	var filler: PackedByteArray = PackedByteArray()
	var _r: int = filler.resize(500)
	for i: int in 3:
		var _n: int = _send(Protocol.CH_EVENTS, [filler])
		var _l: int = g.observe(_server, _conn)
	assert_int(g.bytes_total).is_equal(1500)
	assert_int(g.packets_total).is_equal(3)
	assert_int(g.rate_bps()).is_equal(1500)
	assert_int(_server.stats(_conn).bytes_out).is_equal(0)
