class_name WebSocketTransport extends Transport
## WebSocket transport (04 s6.2, NET-13): the web client's only transport in v1.0 and the native UDP fallback.
## Server: `listen()` binds loopback by default (Caddy terminates wss:// and proxies, 04 s9.3); LAN listen servers
## pass "*" and plain ws://. Client: `connect_to_url("wss://host/match/<id>")`. Single thread, driven from poll().
## Frame = channel u8 + message; every WebSocket frame is one packet (ordered, reliable): `reliable` is ignored.
## Channel byte KEEPALIVE_CHANNEL (0xFE) is transport-internal: [0xFE, kind u8, stamp u32 LE], kind 0 = ping,
## 1 = pong (echo, used for rtt_ms). Never delivered to `packet`. Any received frame counts as liveness.
## Policy (04 s6.2): ping after 10 s without a send; close TIMEOUT after 60 s silence (web peer) or 15 s (native).
## Congestion: the WebSocketPeer outbound buffer above 64 KB (or a refused put_packet) flags the conn congested
## until it drains below 32 KB; `congestion_changed` fires and the bandwidth governor (04 s4.2) acts.

signal congestion_changed(conn: int, congested: bool)

const DEFAULT_BIND: String = "127.0.0.1"           # 04 s6.2: loopback only, Caddy terminates wss
const CLIENT_CONN: int = 1                      # a client's conn id when no conn_allocator is set
const KEEPALIVE_CHANNEL: int = 0xFE
const KEEPALIVE_INTERVAL_MS: int = 10000        # 04 s6.2: ping every 10 s whatever the traffic
const TIMEOUT_WEB_MS: int = 60000               # 04 s6.2
const TIMEOUT_NATIVE_MS: int = 15000            # 04 s6.2
const CONGESTION_ON_BYTES: int = 65536          # 04 s6.2: 64 KB backlog
const CONGESTION_OFF_BYTES: int = 32768
const BUFFER_BYTES: int = 262144                # peer buffers: large enough that 64 KB of backlog is measurable
const _PING: int = 0
const _PONG: int = 1
const _KEEPALIVE_LEN: int = 6

class _Conn extends RefCounted:
	var id: int = 0
	var peer_id: int = 0
	var platform: int = Protocol.Platform.WEB
	var last_rx_ms: int = 0
	var last_ping_ms: int = 0
	var ping_stamp: int = -1                  # outstanding ping's stamp, -1 = none
	var rtt: int = 0
	var congested: bool = false
	var bytes_in: int = 0
	var bytes_out: int = 0
	var packets_in: int = 0
	var packets_out: int = 0

## Optional session-wide id source: `func() -> int` (04 s6.1, as ENetTransport). Unset: 1, 2, 3 ... per transport;
## a client transport's only conn is CLIENT_CONN.
var conn_allocator: Callable = Callable()
## Test hook: added to the monotonic clock so timeout tests do not sleep.
var time_offset_ms: int = 0
var _peer: WebSocketMultiplayerPeer = null
var _is_server: bool = false
var _conns: Dictionary[int, _Conn] = {}
var _by_peer: Dictionary[int, int] = {}
var _next_conn: int = 1
var _closed_events: Array[Vector2i] = []
var _client_up: bool = false
var _client_started: bool = false
var _client_conn: int = CLIENT_CONN


## Server side: listens on `port`. `bind_address` "127.0.0.1" (default, behind Caddy) or "*" (LAN, plain ws://).
func listen(port: int, bind_address: String = DEFAULT_BIND, tls: TLSOptions = null) -> Error:
	_peer = _new_peer()
	_is_server = true
	var err: Error = _peer.create_server(port, bind_address, tls)
	if err != OK:
		_peer = null
		return err
	var _a: int = _peer.peer_connected.connect(_on_peer_connected)
	var _b: int = _peer.peer_disconnected.connect(_on_peer_disconnected)
	return OK


## Client side: connects to `url` (ws:// or wss://). Completion arrives as `connected(CLIENT_CONN)` from poll().
func connect_to_url(url: String, tls: TLSOptions = null) -> Error:
	_peer = _new_peer()
	_is_server = false
	var err: Error = _peer.create_client(url, tls)
	if err != OK:
		_peer = null
		return err
	_client_started = true
	return OK


## Stops listening / drops every connection without events.
func shutdown() -> void:
	if _peer != null:
		_peer.close()
	_peer = null
	_conns.clear()
	_by_peer.clear()
	_client_up = false
	_client_started = false


func is_congested(conn: int) -> bool:
	var c: _Conn = _conns.get(conn)
	return c != null and c.congested


## Session hook: after HELLO reveals the platform, the 60 s / 15 s policy follows it. Unknown conns count as WEB.
func set_platform_hint(conn: int, platform: int) -> void:
	var c: _Conn = _conns.get(conn)
	if c != null:
		c.platform = platform


func platform_hint(conn: int) -> int:
	var c: _Conn = _conns.get(conn)
	return Protocol.Platform.WEB if c == null else c.platform


func kind() -> StringName:
	return &"ws"


func connection_count() -> int:
	return _conns.size()


func rtt_ms(conn: int) -> int:
	var c: _Conn = _conns.get(conn)
	return 0 if c == null else c.rtt


func send(conn: int, channel: int, bytes: PackedByteArray, _reliable: bool) -> void:
	var c: _Conn = _conns.get(conn)
	if _peer == null or c == null or channel < 0 or channel >= Protocol.CHANNEL_COUNT:
		return
	if bytes.size() > Protocol.MAX_RELIABLE_BYTES:
		return
	var frame: PackedByteArray = PackedByteArray([channel])
	frame.append_array(bytes)
	c.bytes_out += bytes.size()
	c.packets_out += 1
	_put(c, frame, channel)


func close(conn: int, _reason: int) -> void:
	var c: _Conn = _conns.get(conn)
	if c == null or _peer == null:
		return
	if _is_server:
		_peer.disconnect_peer(c.peer_id)
	else:
		_peer.close()
		_client_up = false
		_client_started = false
	_drop(c)
	_closed_events.append(Vector2i(conn, DisconnectReason.LOCAL_CLOSE))


func stats(conn: int) -> TransportStats:
	var s: TransportStats = TransportStats.new()
	var c: _Conn = _conns.get(conn)
	if c == null:
		return s
	s.bytes_in = c.bytes_in
	s.bytes_out = c.bytes_out
	s.packets_in = c.packets_in
	s.packets_out = c.packets_out
	c.bytes_in = 0
	c.bytes_out = 0
	c.packets_in = 0
	c.packets_out = 0
	return s


func poll() -> void:
	for ev: Vector2i in _closed_events:
		_emit_disconnected(ev.x, ev.y)
	_closed_events.clear()
	if _peer == null:
		return
	_peer.poll()
	if not _is_server:
		_poll_client_state()
		if _peer == null:
			return
	_drain()
	_housekeeping()


func _new_peer() -> WebSocketMultiplayerPeer:
	var p: WebSocketMultiplayerPeer = WebSocketMultiplayerPeer.new()
	p.outbound_buffer_size = BUFFER_BYTES
	p.inbound_buffer_size = BUFFER_BYTES
	# Godot also refuses frames once the queued message COUNT reaches max_queued_packets (default 4,096), and put_packet
	# still reports OK. Every frame is >= 1 B, so with count cap == byte cap the byte pre-check in _put is the only limit.
	p.max_queued_packets = BUFFER_BYTES
	return p


func _now() -> int:
	return Time.get_ticks_msec() + time_offset_ms


func _alloc() -> int:
	if conn_allocator.is_valid():
		return conn_allocator.call()
	var id: int = _next_conn
	_next_conn += 1
	return id


func _add_conn(peer_id: int, conn_id: int) -> _Conn:
	var c: _Conn = _Conn.new()
	c.id = conn_id
	c.peer_id = peer_id
	c.platform = Protocol.Platform.WEB if _is_server else Protocol.Platform.LINUX
	c.last_rx_ms = _now()
	c.last_ping_ms = c.last_rx_ms
	_conns[conn_id] = c
	_by_peer[peer_id] = conn_id
	return c


func _drop(c: _Conn) -> void:
	var _a: bool = _conns.erase(c.id)
	var _b: bool = _by_peer.erase(c.peer_id)


func _on_peer_connected(peer_id: int) -> void:
	if not _is_server:
		return
	var c: _Conn = _add_conn(peer_id, _alloc())
	_emit_connected(c.id)


func _on_peer_disconnected(peer_id: int) -> void:
	var conn_id: int = _by_peer.get(peer_id, 0)
	var c: _Conn = _conns.get(conn_id)
	if c == null:
		return
	_drop(c)
	_emit_disconnected(c.id, DisconnectReason.REMOTE_CLOSE)


func _poll_client_state() -> void:
	var status: MultiplayerPeer.ConnectionStatus = _peer.get_connection_status()
	if status == MultiplayerPeer.CONNECTION_CONNECTED and not _client_up:
		_client_up = true
		_client_conn = _alloc() if conn_allocator.is_valid() else CLIENT_CONN
		var cc: _Conn = _add_conn(1, _client_conn)
		_emit_connected(cc.id)
	elif status == MultiplayerPeer.CONNECTION_DISCONNECTED and _client_started:
		var was_up: bool = _client_up
		var client_id: int = _client_conn
		_client_up = false
		_client_started = false
		_conns.clear()
		_by_peer.clear()
		_peer = null
		_emit_disconnected(client_id, DisconnectReason.REMOTE_CLOSE if was_up else DisconnectReason.ERROR)


func _drain() -> void:
	while _peer != null and _peer.get_available_packet_count() > 0:
		var from: int = _peer.get_packet_peer()
		var frame: PackedByteArray = _peer.get_packet()
		var conn_id: int = _by_peer.get(from, 0)
		feed_frame(conn_id, frame)


## The one inbound decode path: a raw WebSocket frame from `conn`. Malformed frames (empty, unknown channel byte,
## bad keep-alive length) are dropped silently; never throws. Public so the fuzz test can drive it without a socket.
func feed_frame(conn: int, frame: PackedByteArray) -> void:
	var c: _Conn = _conns.get(conn)
	if c == null or frame.is_empty():
		return
	c.last_rx_ms = _now()
	var ch: int = frame[0]
	if ch == KEEPALIVE_CHANNEL:
		_on_keepalive(c, frame)
	elif ch < Protocol.CHANNEL_COUNT:
		c.bytes_in += frame.size() - 1
		c.packets_in += 1
		_emit_packet(c.id, ch, frame.slice(1))


func _on_keepalive(c: _Conn, frame: PackedByteArray) -> void:
	if frame.size() != _KEEPALIVE_LEN:
		return
	var stamp: int = frame.decode_u32(2)
	if frame[1] == _PING:
		_send_keepalive(c, _PONG, stamp)
	elif frame[1] == _PONG and c.ping_stamp == stamp:
		c.ping_stamp = -1
		var sample: int = (_now() - stamp) & 0xFFFFFFFF
		c.rtt = sample if c.rtt == 0 else roundi((c.rtt * 3 + sample) * 0.25)


func _send_keepalive(c: _Conn, kind_byte: int, stamp: int) -> void:
	var f: PackedByteArray = PackedByteArray()
	var _r: int = f.resize(_KEEPALIVE_LEN)
	f[0] = KEEPALIVE_CHANNEL
	f[1] = kind_byte
	f.encode_u32(2, stamp & 0xFFFFFFFF)
	_put(c, f)


func _housekeeping() -> void:
	var now: int = _now()
	var ids: Array[int] = _conns.keys()
	for id: int in ids:
		var c: _Conn = _conns.get(id)
		if c == null:
			continue
		var limit: int = TIMEOUT_WEB_MS if c.platform == Protocol.Platform.WEB else TIMEOUT_NATIVE_MS
		if now - c.last_rx_ms > limit:
			if _is_server:
				_peer.disconnect_peer(c.peer_id)
			else:
				_peer.close()
				_client_up = false
				_client_started = false
			_drop(c)
			_emit_disconnected(id, DisconnectReason.TIMEOUT)
			continue
		if now - c.last_ping_ms >= KEEPALIVE_INTERVAL_MS:
			c.last_ping_ms = now
			c.ping_stamp = now & 0xFFFFFFFF
			_send_keepalive(c, _PING, c.ping_stamp)
		_update_congestion(c)


func _put(c: _Conn, frame: PackedByteArray, channel: int = -1) -> void:
	if _is_server:
		_peer.set_target_peer(c.peer_id)
	else:
		_peer.set_target_peer(MultiplayerPeer.TARGET_PEER_SERVER)
	# WebSocketMultiplayerPeer.put_packet reports OK even when the peer's outbound ring refuses the frame, so the
	# room is checked here against the same limit (outbound_buffer_size) before sending.
	var ws: WebSocketPeer = _peer.get_peer(c.peer_id)
	var queued: int = 0 if ws == null else ws.get_current_outbound_buffered_amount()
	var refused: bool = queued + frame.size() > BUFFER_BYTES
	if not refused:
		refused = _peer.put_packet(frame) != OK
	_update_congestion(c, refused)
	if refused and (channel == Protocol.CH_CONTROL or channel == Protocol.CH_EVENTS):
		_fail_reliable(c)


## A refused frame on a reliable channel would leave a hole in an ordered stream: close with ERROR so the session
## takes the reconnect / keyframe path (invariant W6). The event fires from the next poll().
func _fail_reliable(c: _Conn) -> void:
	if _is_server:
		_peer.disconnect_peer(c.peer_id)
	else:
		_peer.close()
		_client_up = false
		_client_started = false
	_drop(c)
	_closed_events.append(Vector2i(c.id, DisconnectReason.ERROR))


func _update_congestion(c: _Conn, refused: bool = false) -> void:
	var ws: WebSocketPeer = _peer.get_peer(c.peer_id)
	var queued: int = 0 if ws == null else ws.get_current_outbound_buffered_amount()
	var now_congested: bool = c.congested
	if refused or queued > CONGESTION_ON_BYTES:
		now_congested = true
	elif queued < CONGESTION_OFF_BYTES:
		now_congested = false
	if now_congested != c.congested:
		c.congested = now_congested
		congestion_changed.emit(c.id, now_congested)

