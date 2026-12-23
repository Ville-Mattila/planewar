class_name DualListenerRig extends RefCounted
## NET-24 (04 s15.2 dual_listener_test): one ServerSession with an ENet and a WebSocket listener on real loopback
## sockets, 4 ENetTransport + 4 WebSocketTransport ClientSessions in the same process, the 400-entity CanonicalScene.
## `step` = one server tick then one tick of every client, paced at 30 Hz wall time (netem delays are wall time).
## `measure` returns the per-client numbers; `failures` is the pass rule (correctness only; time is PerfGate's).
## timing: runaway guards only (R0 B.17 A-97)
##
## Link bytes per second per client = payload + packet headers, per sim second (bytes per tick x 30):
##   ENet: MEASURED on the server host (UDP payload bytes incl. ENet headers, acks, pings and resends, plus 28 B of
##         UDP + IPv4 per datagram), the 4 ENet peers' mean header share added to each peer's payload.
##   WS:   ESTIMATED as one TCP segment per frame (channel byte + 2 B WebSocket header + 40 B TCP + IPv4); Godot does
##         not expose segments and TCP may coalesce, so this is the upper bound.

const HOST: String = "127.0.0.1"
const ENET_CLIENTS: int = 4
const WS_CLIENTS: int = 4
const CLIENTS: int = 8
const HZ: int = 30
const TICK_USEC: int = 33333
const BYTES_PER_S_CAP: float = 30000.0      ## 01 s8.3, 04 s4.6
## Least share of window ticks on which a client decodes a snapshot: TARGET (01 ADR-07, 04 s15.1) loses 3 % of packets,
## plus margin. Below it the run fails: the other channel-2 packets of a tick must cost no snapshot (R0 A-192, NET-69).
const SNAPSHOT_RATIO_TARGET: float = 0.9
## A run below this achieved server tick rate was on an overloaded machine, where the ratio can miss its target with no
## network defect (0.884 at about 24.5 ticks/s, PR #333 review); the failure line says which of the two it was.
const HZ_HELD: float = 29.0
const UDP_IP_BYTES: int = 28
const WS_EST_BYTES: int = 43
const ENET_PROTOCOL_HEADER: int = 4         ## per datagram, for the once-per-tick flush estimate
const ENET_DATAGRAM_PAYLOAD: int = 1372     ## ENet MTU 1,392 less headers, for the same estimate
const BIND_TRIES: int = 20


class Report extends RefCounted:
	var ticks: int = 0
	var wall_s: float = 0.0
	var playing: int = 0                    ## clients PLAYING on both ends at the end of the window
	var kinds: PackedStringArray = PackedStringArray()      ## per peer: enet / ws
	var payload_bps: PackedFloat64Array = PackedFloat64Array()
	var link_bps: PackedFloat64Array = PackedFloat64Array()
	var second_bps: PackedFloat64Array = PackedFloat64Array()   ## link B/s of every peer in every 1 s slice
	var packets_ps: float = 0.0             ## messages per second per client (mean)
	var enet_datagrams_ps: float = 0.0      ## UDP datagrams per second per ENet client
	var enet_header_bps: float = 0.0        ## measured ENet + UDP + IPv4 overhead per ENet client
	var enet_flush_saving_bps: float = 0.0  ## estimate: what one flush per tick would save per ENet client
	var tick_p50_us: int = 0
	var tick_p95_us: int = 0
	var tick_p99_us: int = 0
	var max_unreliable: int = 0
	var malformed: int = 0
	var snapshot_ratio_min: float = 0.0
	var snapshot_ratios: PackedFloat64Array = PackedFloat64Array()  ## per client: ENet 0..3, then WS
	var enet_rtt_min_ms: int = 0
	var entities: int = 0


var world: PerfTickWorld
var session: ServerSession
var enet: ENetTransport = null
var ws: WebSocketTransport = null
var clients: Array[ClientSession] = []
var links: Array[Transport] = []
var last_server_us: int = 0
var _hinted: PackedByteArray = PackedByteArray()
var _decoded: PackedInt32Array = PackedInt32Array()     ## per client: distinct snapshot ticks decoded
var _next_due: int = 0


## Builds the scene, binds both listeners on loopback and starts the 8 connects; false when a socket would not open.
func open() -> bool:
	world = CanonicalScene.dual_world()
	var content: ContentSet = WorldTestKit.content()
	session = ServerSession.new(world.world, content, CanonicalScene.driver(world))
	enet = ENetTransport.new_server()
	if enet.listen(0, ENetTransport.MAX_CLIENTS, HOST) != OK:
		return false
	ws = WebSocketTransport.new()
	var ws_port: int = 0
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.randomize()
	for _i: int in BIND_TRIES:
		var port: int = rng.randi_range(20000, 40000)
		if ws.listen(port) == OK:
			ws_port = port
			break
	if ws_port == 0:
		return false
	session.add_transport(enet)
	session.add_transport(ws)
	for k: int in CLIENTS:
		session.add_human_seat(k, k)
		if not _add_client(k, content, ws_port):
			return false
	_next_due = Time.get_ticks_usec()
	return true


func _add_client(k: int, content: ContentSet, ws_port: int) -> bool:
	var link: Transport
	var platform: int = Protocol.Platform.LINUX
	if k < ENET_CLIENTS:
		var e: ENetTransport = ENetTransport.new_client()
		if e.connect_to(HOST, enet.bound_port()) != OK:
			return false
		link = e
	else:
		var w: WebSocketTransport = WebSocketTransport.new()
		if w.connect_to_url("ws://%s:%d" % [HOST, ws_port]) != OK:
			return false
		link = w
		platform = Protocol.Platform.WEB
	var cs: ClientSession = ClientSession.new(link, k)
	cs.configure(content, world.world.terrain())
	var _ok: bool = cs.hello(ServerRig.zero_hash(), PackedByteArray([1, 2, 3]), platform,
			Protocol.WireInputClass.POINTER, Protocol.Role.PLAYER)
	clients.append(cs)
	links.append(link)
	var _h: bool = _hinted.push_back(0)
	var _d: bool = _decoded.push_back(0)
	return true


## One paced server tick and client ticks.
func step() -> void:
	var wait: int = _next_due - Time.get_ticks_usec()
	if wait > 0:
		OS.delay_usec(wait)
	_next_due = maxi(_next_due + TICK_USEC, Time.get_ticks_usec() - TICK_USEC)
	world.top_up()
	var t0: int = Time.get_ticks_usec()
	session.tick()
	last_server_us = Time.get_ticks_usec() - t0
	for k: int in clients.size():
		var cs: ClientSession = clients[k]
		var newest: int = cs.decoder.store.newest_tick
		cs.tick()
		_decoded[k] += ticks_decoded(cs.decoder.store, newest)
		if cs.state == ClientSession.State.LOADING:
			if _hinted[k] == 0:
				_hinted[k] = 1
				links[k].send(1, Protocol.CH_CONTROL, CanonicalScene.hint(cs.team), true)   # a client's only conn is 1
			cs.mark_loaded(ServerRig.zero_hash())


## Distinct ticks after `after_tick` that `store` (a client's) holds a decoded frame of: a tick split over several packets
## counts once, a tick overtaken by a newer one never.
static func ticks_decoded(store: BaselineStore, after_tick: int) -> int:
	var n: int = 0
	for t: int in range(maxi(after_tick, store.newest_tick - BaselineStore.DEPTH) + 1, store.newest_tick + 1):
		n += 1 if store.frame_at(t) != null else 0
	return n


func playing_count() -> int:
	var n: int = 0
	for cs: ClientSession in clients:
		if cs.state == ClientSession.State.PLAYING:
			n += 1
	var server_n: int = 0
	for p: ServerPeer in session.peers():
		if p.is_playing():
			server_n += 1
	return mini(n, server_n)


## Steps until all 8 clients play; false after `max_ms`.
func join(max_ms: int = 30000) -> bool:
	var t0: int = Time.get_ticks_msec()
	while playing_count() < CLIENTS:
		if Time.get_ticks_msec() - t0 > max_ms:
			return false
		step()
	return true


## Runs `ticks` more ticks and reports them.
func measure(ticks: int) -> Report:
	var r: Report = Report.new()
	r.ticks = ticks
	var peers: Array[ServerPeer] = session.peers().duplicate()
	var n: int = peers.size()
	var bytes0: PackedInt64Array = PackedInt64Array()
	var packets0: PackedInt64Array = PackedInt64Array()
	var decoded0: PackedInt32Array = _decoded.duplicate()
	for p: ServerPeer in peers:
		var _b: bool = bytes0.push_back(_sum(p.bytes_out))
		var _c: bool = packets0.push_back(_sum(p.packets_out))
		var _k: bool = r.kinds.push_back(String(p.link.transport.kind()))
	var _d0: int = _pop_host(ENetConnection.HOST_TOTAL_SENT_DATA)
	var _g0: int = _pop_host(ENetConnection.HOST_TOTAL_SENT_PACKETS)
	var times: PackedInt32Array = PackedInt32Array()
	var sec_bytes: PackedInt64Array = bytes0.duplicate()
	var sec_packets: PackedInt64Array = packets0.duplicate()
	var sec_ticks: int = 0
	var enet_data: int = 0
	var enet_grams: int = 0
	var enet_payload: int = 0
	var start: int = Time.get_ticks_usec()
	for t: int in ticks:
		step()
		var _t: bool = times.push_back(last_server_us)
		sec_ticks += 1
		if sec_ticks < HZ and t != ticks - 1:
			continue
		var data: int = _pop_host(ENetConnection.HOST_TOTAL_SENT_DATA)
		var grams: int = _pop_host(ENetConnection.HOST_TOTAL_SENT_PACKETS)
		var payload: PackedInt64Array = PackedInt64Array()
		var sent: PackedInt64Array = PackedInt64Array()
		var sec_enet: int = 0
		for i: int in n:
			var b: int = _sum(peers[i].bytes_out)
			var c: int = _sum(peers[i].packets_out)
			var _x: bool = payload.push_back(b - sec_bytes[i])
			var _y: bool = sent.push_back(c - sec_packets[i])
			sec_bytes[i] = b
			sec_packets[i] = c
			if r.kinds[i] == "enet":
				sec_enet += payload[i]
		enet_data += data
		enet_grams += grams
		enet_payload += sec_enet
		var header: float = float(data + grams * UDP_IP_BYTES - sec_enet) / float(ENET_CLIENTS)
		for i: int in n:
			var over: float = header if r.kinds[i] == "enet" else float(sent[i] * WS_EST_BYTES)
			var _z: bool = r.second_bps.push_back((float(payload[i]) + over) * float(HZ) / float(sec_ticks))
		sec_ticks = 0
	r.wall_s = float(Time.get_ticks_usec() - start) / 1.0e6
	var sim_s: float = float(ticks) / float(HZ)
	r.enet_datagrams_ps = float(enet_grams) / sim_s / float(ENET_CLIENTS)
	r.enet_header_bps = float(enet_data + enet_grams * UDP_IP_BYTES - enet_payload) / sim_s / float(ENET_CLIENTS)
	var per_tick: float = float(enet_payload) / float(ticks * ENET_CLIENTS)
	var coalesced_ps: float = float(maxi(ceili(per_tick / float(ENET_DATAGRAM_PAYLOAD)), 1) * HZ)
	r.enet_flush_saving_bps = maxf(r.enet_datagrams_ps - coalesced_ps, 0.0) * float(UDP_IP_BYTES + ENET_PROTOCOL_HEADER)
	for i: int in n:
		var pay: float = float(_sum(peers[i].bytes_out) - bytes0[i]) / sim_s
		var msgs: float = float(_sum(peers[i].packets_out) - packets0[i]) / sim_s
		var _p: bool = r.payload_bps.push_back(pay)
		var _l: bool = r.link_bps.push_back(pay + (r.enet_header_bps if r.kinds[i] == "enet" else msgs * WS_EST_BYTES))
		r.packets_ps += msgs / float(n)
		r.max_unreliable = maxi(r.max_unreliable, peers[i].max_unreliable)
	r.snapshot_ratio_min = 1.0
	for k: int in clients.size():
		var cs: ClientSession = clients[k]
		var ratio: float = float(_decoded[k] - decoded0[k]) / float(ticks)
		var _q: bool = r.snapshot_ratios.push_back(ratio)
		r.snapshot_ratio_min = minf(r.snapshot_ratio_min, ratio)
		r.malformed += cs.malformed + cs.decoder.malformed + cs.keyframes.malformed
	r.playing = playing_count()
	r.enet_rtt_min_ms = -1
	for k: int in ENET_CLIENTS:
		var rtt: int = links[k].rtt_ms(1)
		r.enet_rtt_min_ms = rtt if r.enet_rtt_min_ms < 0 else mini(r.enet_rtt_min_ms, rtt)
	times.sort()
	r.tick_p50_us = percentile_i(times, 0.5)
	r.tick_p95_us = percentile_i(times, 0.95)
	r.tick_p99_us = percentile_i(times, 0.99)
	r.entities = session.feed.filler.frame.count
	return r


func close() -> void:
	for t: Transport in links:
		if t is ENetTransport:
			(t as ENetTransport).shutdown()
		else:
			(t as WebSocketTransport).shutdown()
	if enet != null:
		enet.shutdown()
	if ws != null:
		ws.shutdown()


## Achieved server ticks per second over the measured window.
static func tick_rate(r: Report) -> float:
	return float(r.ticks) / r.wall_s if r.wall_s > 0.0 else 0.0


## Why the run does not pass (empty: it does). `latency_ms` is the preset's one-way delay the link must show: with
## netem not applied the ENet round trip stays near zero and the run fails rather than passing as TARGET.
static func failures(r: Report, latency_ms: float = 0.0) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	if r.playing != CLIENTS:
		var _a: bool = out.push_back("%d of %d clients PLAYING" % [r.playing, CLIENTS])
	if r.link_bps.size() != CLIENTS:
		var _b: bool = out.push_back("%d of %d clients measured" % [r.link_bps.size(), CLIENTS])
	for i: int in r.link_bps.size():
		if r.link_bps[i] > BYTES_PER_S_CAP:
			var _c: bool = out.push_back("client %d (%s) %.0f B/s > %.0f" % [i, r.kinds[i], r.link_bps[i], BYTES_PER_S_CAP])
	if r.max_unreliable > Protocol.MAX_UNRELIABLE_BYTES:
		var _d: bool = out.push_back("unreliable packet of %d B > %d" % [r.max_unreliable, Protocol.MAX_UNRELIABLE_BYTES])
	if r.malformed > 0:
		var _e: bool = out.push_back("%d MALFORMED decodes" % r.malformed)
	if r.snapshot_ratio_min < SNAPSHOT_RATIO_TARGET:
		var _f: bool = out.push_back("a client decoded snapshots on %.3f of ticks < %.2f; the server ran %.1f of %d ticks/s (%s)" % [
				r.snapshot_ratio_min, SNAPSHOT_RATIO_TARGET, tick_rate(r), HZ,
				"slow runner, not proof of a network defect" if tick_rate(r) < HZ_HELD else "the runner kept up: suspect the network"])
	if float(r.enet_rtt_min_ms) < latency_ms * 1.5:
		var _g: bool = out.push_back("ENet rtt %d ms: the %.0f ms one-way delay is not applied (tools/netem.sh)"
				% [r.enet_rtt_min_ms, latency_ms])
	return out


## The perf/history.jsonl row of the decode ratio (without sha / runner / scenario): per-transport minima and the
## target; p50 / p95 / p99 are over the 8 clients.
static func ratio_row(r: Report) -> Dictionary:
	var enet_min: float = 1.0e9
	var ws_min: float = 1.0e9
	for k: int in r.snapshot_ratios.size():                   # client order: ENet first, then WS
		if k < ENET_CLIENTS:
			enet_min = minf(enet_min, r.snapshot_ratios[k])
		else:
			ws_min = minf(ws_min, r.snapshot_ratios[k])
	return {"row": "snapshot_decode_ratio", "p50": percentile_f(r.snapshot_ratios, 0.5),
		"p95": percentile_f(r.snapshot_ratios, 0.95), "p99": percentile_f(r.snapshot_ratios, 0.99),
		"enet_min": enet_min, "ws_min": ws_min, "target": SNAPSHOT_RATIO_TARGET}


static func percentile_i(sorted: PackedInt32Array, q: float) -> int:
	return 0 if sorted.is_empty() else sorted[clampi(ceili(q * float(sorted.size())) - 1, 0, sorted.size() - 1)]


static func percentile_f(values: PackedFloat64Array, q: float) -> float:
	if values.is_empty():
		return 0.0
	var s: PackedFloat64Array = values.duplicate()
	s.sort()
	return s[clampi(ceili(q * float(s.size())) - 1, 0, s.size() - 1)]


## Reading ENet's host counters is test-only instrumentation; ENetTransport has no public accessor for them.
func _pop_host(stat: ENetConnection.HostStatistic) -> int:
	return roundi(enet._host.pop_statistic(stat))


static func _sum(a: PackedInt64Array) -> int:
	var n: int = 0
	for v: int in a:
		n += v
	return n
