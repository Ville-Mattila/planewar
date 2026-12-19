class_name ENetTransport extends Transport
## ENet (UDP) transport for native peers (04 s6.2, NET-12). Drives an `ENetConnection` host directly (no
## SceneMultiplayer, no Nodes, no threads): poll() services the host and emits connected / packet / disconnected
## synchronously. Four ENet channels carry the four protocol channels; the channel's Protocol.CHANNEL_MODE picks the
## ENet packet flags (reliable ordered, unreliable unsequenced, unreliable sequenced). Connection ids come from
## `conn_allocator` (the ServerSession's session-wide counter, 04 s6.1) or an internal counter, so an ENet peer and a
## WebSocket peer never share an id. Disconnect reasons: TIMEOUT (ENet gave up on the peer: its disconnect event
## carries data 0, which no graceful close sends), REMOTE_CLOSE (peer sent a disconnect), LOCAL_CLOSE (close()), ERROR (a connect attempt that never completed). No compression (04 s6.3).

const MAX_CLIENTS: int = 16
const TIMEOUT_LIMIT_MS: int = 1000          # ENetPacketPeer.set_timeout(limit, minimum, maximum), 04 s6.2
const TIMEOUT_MIN_MS: int = 5000
const TIMEOUT_MAX_MS: int = 15000
const MAX_EVENTS_PER_POLL: int = 2048
const DISCONNECT_DATA_BASE: int = 1         # ENet disconnect data = BASE + reason; 0 means the peer never said goodbye
const PACKET_LOSS_SCALE: float = 65536.0   # ENet PEER_PACKET_LOSS is a fraction of 65536

class _Peer extends RefCounted:
	var conn: int = 0
	var peer: ENetPacketPeer = null
	var established: bool = false
	var closing: bool = false
	var bytes_in: int = 0
	var bytes_out: int = 0
	var packets_in: int = 0
	var packets_out: int = 0

## Optional session-wide id source: `func() -> int`. Unset: 1, 2, 3 ... per transport.
var conn_allocator: Callable = Callable()
var timeout_limit_ms: int = TIMEOUT_LIMIT_MS
var timeout_min_ms: int = TIMEOUT_MIN_MS
var timeout_max_ms: int = TIMEOUT_MAX_MS

var _host: ENetConnection = null
var _is_server: bool = false
var _by_conn: Dictionary[int, _Peer] = {}
var _by_peer: Dictionary[int, _Peer] = {}      # ENetPacketPeer instance id -> record
var _next_conn: int = 1
var _closed_events: Array[Vector2i] = []       # (conn, reason) for local close() and failed connects


## ENet packet flags for a protocol channel (04 s2.1): reliable for 0 and 3, unreliable unsequenced for 1,
## unreliable sequenced (stale dropped) for 2. Out-of-range channels return -1.
static func flags_for_channel(channel: int) -> int:
	if channel < 0 or channel >= Protocol.CHANNEL_COUNT:
		return -1
	match Protocol.CHANNEL_MODE[channel]:
		Protocol.ChannelMode.RELIABLE_ORDERED:
			return ENetPacketPeer.FLAG_RELIABLE
		Protocol.ChannelMode.UNRELIABLE:
			return ENetPacketPeer.FLAG_UNSEQUENCED
		_:
			return 0


static func new_server() -> ENetTransport:
	var t: ENetTransport = ENetTransport.new()
	t._is_server = true
	return t


static func new_client() -> ENetTransport:
	return ENetTransport.new()


## Server: bind `port` (0 picks a free one, see bound_port()) on `bind_address` ("*" = all interfaces).
func listen(port: int, max_clients: int = MAX_CLIENTS, bind_address: String = "*") -> Error:
	assert(_is_server)
	_host = ENetConnection.new()
	var err: Error = _host.create_host_bound(bind_address, port, max_clients, Protocol.CHANNEL_COUNT, 0, 0)
	if err != OK:
		_host = null
		return err
	_host.compress(ENetConnection.COMPRESS_NONE)
	return OK


## Client: start connecting; `connected` fires from poll() once the handshake completes, `disconnected` with
## ERROR if it never does.
func connect_to(host: String, port: int) -> Error:
	assert(not _is_server)
	_host = ENetConnection.new()
	var err: Error = _host.create_host(1, Protocol.CHANNEL_COUNT, 0, 0)
	if err != OK:
		_host = null
		return err
	_host.compress(ENetConnection.COMPRESS_NONE)
	var peer: ENetPacketPeer = _host.connect_to_host(host, port, Protocol.CHANNEL_COUNT, 0)
	if peer == null:
		_host = null
		return ERR_CANT_CONNECT
	peer.set_timeout(timeout_limit_ms, timeout_min_ms, timeout_max_ms)
	var _rec: _Peer = _register(peer)
	return OK


func is_open() -> bool:
	return _host != null


## Local UDP port of the host (the ephemeral one when listen(0) was used); 0 when closed.
func bound_port() -> int:
	return 0 if _host == null else _host.get_local_port()


func connection_count() -> int:
	return _by_conn.size()


func is_connected_to(conn: int) -> bool:
	var r: _Peer = _by_conn.get(conn)
	return r != null and r.established and not r.closing


## Closes the host: every peer gets a disconnect (flushed) and the socket is released. No signals.
func shutdown() -> void:
	if _host == null:
		return
	for id: int in _by_conn:
		_by_conn[id].peer.peer_disconnect_now(DISCONNECT_DATA_BASE + DisconnectReason.LOCAL_CLOSE)
	_host.flush()
	_host.destroy()
	_host = null
	_by_conn.clear()
	_by_peer.clear()
	_closed_events.clear()


func kind() -> StringName:
	return &"enet"


func rtt_ms(conn: int) -> int:
	var r: _Peer = _by_conn.get(conn)
	if r == null or not r.established:
		return 0
	return roundi(r.peer.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME))


func send(conn: int, channel: int, bytes: PackedByteArray, _reliable: bool) -> void:
	var r: _Peer = _by_conn.get(conn)
	var flags: int = flags_for_channel(channel)
	if r == null or flags < 0 or not r.established or r.closing:
		return
	if r.peer.send(channel, bytes, flags) == OK:
		_host.flush()                              # on the wire now, not at the next poll()
		r.bytes_out += bytes.size()
		r.packets_out += 1


## Graceful: the disconnect (with BASE + `reason` as the ENet data word) is flushed now; `disconnected(conn, LOCAL_CLOSE)`
## fires on the next poll() and the connection is dead for send() immediately.
func close(conn: int, reason: int) -> void:
	var r: _Peer = _by_conn.get(conn)
	if r == null or r.closing:
		return
	r.closing = true
	r.peer.peer_disconnect_later(DISCONNECT_DATA_BASE + reason)    # queued reliable packets go out first
	_host.flush()
	_closed_events.append(Vector2i(conn, DisconnectReason.LOCAL_CLOSE))


func stats(conn: int) -> TransportStats:
	var s: TransportStats = TransportStats.new()
	var r: _Peer = _by_conn.get(conn)
	if r == null:
		return s
	s.bytes_in = r.bytes_in
	s.bytes_out = r.bytes_out
	s.packets_in = r.packets_in
	s.packets_out = r.packets_out
	if r.established:
		s.loss_estimate = clampf(r.peer.get_statistic(ENetPacketPeer.PEER_PACKET_LOSS) / PACKET_LOSS_SCALE, 0.0, 1.0)
	r.bytes_in = 0
	r.bytes_out = 0
	r.packets_in = 0
	r.packets_out = 0
	return s


func poll() -> void:
	if _closed_events.size() > 0:
		var pending: Array[Vector2i] = _closed_events.duplicate()
		_closed_events.clear()
		for ev: Vector2i in pending:
			_drop_if_gone(ev.x)
			_emit_disconnected(ev.x, ev.y)
	if _host == null:
		return
	for _i: int in MAX_EVENTS_PER_POLL:
		var ev: Array = _host.service(0)
		var type: int = ev[0]
		if type == ENetConnection.EVENT_NONE:
			return
		if type == ENetConnection.EVENT_ERROR:
			return
		var peer: ENetPacketPeer = ev[1]
		var data: int = ev[2]
		var channel: int = ev[3]
		_handle(type, peer, data, channel)


func _handle(type: int, peer: ENetPacketPeer, data: int, channel: int) -> void:
	if peer == null:
		return
	var r: _Peer = _by_peer.get(peer.get_instance_id())
	match type:
		ENetConnection.EVENT_CONNECT:
			if r == null:
				r = _register(peer)
			r.established = true
			peer.set_timeout(timeout_limit_ms, timeout_min_ms, timeout_max_ms)
			_emit_connected(r.conn)
		ENetConnection.EVENT_RECEIVE:
			_receive(r, peer, channel)
		ENetConnection.EVENT_DISCONNECT:
			_on_gone(r, data == 0)


func _receive(r: _Peer, peer: ENetPacketPeer, ch: int) -> void:
	var bytes: PackedByteArray = peer.get_packet()
	if r == null or r.closing or not r.established:
		return
	r.bytes_in += bytes.size()
	r.packets_in += 1
	_emit_packet(r.conn, ch, bytes)


func _on_gone(r: _Peer, timed_out: bool) -> void:
	if r == null:
		return
	var _e1: bool = _by_conn.erase(r.conn)
	var _e2: bool = _by_peer.erase(r.peer.get_instance_id())
	if r.closing:
		return                                      # disconnected(LOCAL_CLOSE) was already queued by close()
	if not r.established:
		_emit_disconnected(r.conn, DisconnectReason.ERROR)
	elif timed_out:
		_emit_disconnected(r.conn, DisconnectReason.TIMEOUT)
	else:
		_emit_disconnected(r.conn, DisconnectReason.REMOTE_CLOSE)


func _drop_if_gone(conn: int) -> void:
	var r: _Peer = _by_conn.get(conn)
	if r == null:
		return
	var _e1: bool = _by_conn.erase(conn)
	var _e2: bool = _by_peer.erase(r.peer.get_instance_id())


func _register(peer: ENetPacketPeer) -> _Peer:
	var r: _Peer = _Peer.new()
	r.conn = conn_allocator.call() if conn_allocator.is_valid() else _alloc()
	r.peer = peer
	_by_conn[r.conn] = r
	_by_peer[peer.get_instance_id()] = r
	return r


func _alloc() -> int:
	var id: int = _next_conn
	_next_conn += 1
	return id
