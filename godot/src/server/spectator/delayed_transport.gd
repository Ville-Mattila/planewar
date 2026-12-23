class_name DelayedTransport extends Transport
## The 04 s13.3 spectator delay (NET-26), one per delayed spectator link: it stands in for the link's Transport, so every
## message any code sends to that link waits `delay_ticks` session ticks, and a new sender cannot forget the delay. Only
## the ids in `IMMEDIATE` go out at once: WELCOME (the map must load; its tick is already delayed), REFUSE and
## ADMIN_NOTICE (the link closes before a delayed one could leave) and PONG (clock sync; its tick is already delayed).
## Held messages keep their send order. A SNAPSHOT is released on CH_EVENTS (reliable, ordered): the server cannot wait
## 10 s for an ack, so it takes each queued snapshot as received and deltas the next against it, which holds only when
## none is lost or overtakes the ENTITY_META / KEYFRAME it needs.
##
## The buffer is bounded by time; `cap_bytes` (match_rules `spectator_buffer_kb`) only paces it (R0 B.42 A-202, design
## values, not measurements): above SHOTS_OFF_PERCENT of the cap no PROJECTILE_BATCH is kept until it is back under
## SHOTS_ON_PERCENT, above the cap snapshot
## ticks are skipped on an even stride chosen once per STRIDE_PERIOD, and past PAUSE_FACTOR x the cap snapshots pause
## until it is under the cap again (the feed then sends a KEYFRAME(ALL)). Nothing else is ever dropped and the link never
## closes for buffer bytes. A link that does not keep up shows in `unacked_bytes` (A-203: Godot exposes no unsent ENet
## backlog, so the bytes released since the client's last SNAPSHOT_ACK are counted).

const SHOTS_OFF_PERCENT: int = 75                       ## A-202 (3c): off above, ...
const SHOTS_ON_PERCENT: int = 50                        ## ... and on again under
const MIN_STRIDE: int = 2                               ## A-202 (3d): clamp(ceil(bytes / cap), 2, 3) above the cap
const MAX_STRIDE: int = 3
const STRIDE_PERIOD: int = InterestClient.C_PERIOD      ## A-202 (3d): the stride changes on these ticks only
const PAUSE_FACTOR: int = 2                             ## A-202 (5)
const MAX_SKIP_TICKS: int = 8                           ## A-202: no snapshot gap passes this while not paused
const IMMEDIATE: PackedByteArray = [Protocol.WELCOME, Protocol.REFUSE, Protocol.ADMIN_NOTICE, Protocol.PONG]
const _COMPACT_AT: int = 256

var inner: Transport
var delay_ticks: int = 0
var cap_bytes: int = 0
var tick: int = 0                           ## `advance` counts it, once per session tick
var buffered_bytes: int = 0
var peak_bytes: int = 0
var stride: int = 1                         ## snapshot every `stride` ticks
var paused: bool = false
var shots_off: bool = false
var released_bytes: int = 0                 ## everything handed to `inner` through the buffer
var _resumed: bool = false
var _acked_bytes: int = 0
var _marks: PackedInt64Array = PackedInt64Array()   ## (snapshot / keyframe tick, released_bytes after it) pairs
var _mark_head: int = 0
var _due: PackedInt64Array = PackedInt64Array()
var _conn: PackedInt32Array = PackedInt32Array()
var _channel: PackedByteArray = PackedByteArray()
var _bytes: Array[PackedByteArray] = []
var _head: int = 0


func _init(p_inner: Transport, p_delay_ticks: int, p_cap_bytes: int) -> void:
	inner = p_inner
	delay_ticks = maxi(p_delay_ticks, 0)
	cap_bytes = maxi(p_cap_bytes, 1)


func send(conn: int, channel: int, bytes: PackedByteArray, reliable: bool) -> void:
	if bytes.is_empty():
		return
	if IMMEDIATE.has(bytes[0]):
		inner.send(conn, channel, bytes, reliable)
		return
	if bytes[0] == Protocol.PROJECTILE_BATCH and _shots_muted():
		return
	var ch: int = Protocol.CH_EVENTS if bytes[0] == Protocol.SNAPSHOT else channel
	buffered_bytes += bytes.size()
	peak_bytes = maxi(peak_bytes, buffered_bytes)
	var _a: bool = _due.push_back(tick + delay_ticks)
	var _b: bool = _conn.push_back(conn)
	var _c: bool = _channel.push_back(ch)
	_bytes.append(bytes)


func _shots_muted() -> bool:
	if buffered_bytes * 100 > cap_bytes * SHOTS_OFF_PERCENT:
		shots_off = true
	elif buffered_bytes * 100 < cap_bytes * SHOTS_ON_PERCENT:
		shots_off = false
	return shots_off


## True when this tick's SNAPSHOT may be built. A skipped tick breaks nothing: the next one deltas the last one queued.
func snapshot_due() -> bool:
	return not paused and tick % stride == 0


## True once after a pause ended.
func take_resume() -> bool:
	var was: bool = _resumed
	_resumed = false
	return was


## The client has everything up to the snapshot of `acked_tick` (its SNAPSHOT_ACK; never a delta base here).
func ack(acked_tick: int) -> void:
	while _mark_head < _marks.size() and _marks[_mark_head] <= acked_tick:
		_acked_bytes = _marks[_mark_head + 1]
		_mark_head += 2
	if _mark_head >= _COMPACT_AT:
		_marks = _marks.slice(_mark_head)
		_mark_head = 0


## Bytes released since the client's last acknowledged snapshot; 0 until a first one has left (nothing to ack before).
func unacked_bytes() -> int:
	return 0 if _marks.is_empty() else released_bytes - _acked_bytes


## Held messages.
func held() -> int:
	return _due.size() - _head


## Once per session tick, before anything is sent: releases what has waited `delay_ticks`, in send order.
func advance() -> void:
	tick += 1
	while _head < _due.size() and _due[_head] <= tick:
		_release(_head)
		_head += 1
	if _head >= _COMPACT_AT:
		_due = _due.slice(_head)
		_conn = _conn.slice(_head)
		_channel = _channel.slice(_head)
		_bytes = _bytes.slice(_head)
		_head = 0
	_pace()


func close(conn: int, reason: int) -> void:
	inner.close(conn, reason)


func stats(conn: int) -> TransportStats:
	return inner.stats(conn)


func rtt_ms(conn: int) -> int:
	return inner.rtt_ms(conn)


func kind() -> StringName:
	return inner.kind()


func platform_hint(conn: int) -> int:
	return inner.platform_hint(conn)


func _release(i: int) -> void:
	var b: PackedByteArray = _bytes[i]
	_bytes[i] = PackedByteArray()
	buffered_bytes -= b.size()
	released_bytes += b.size()
	if b[0] == Protocol.SNAPSHOT or b[0] == Protocol.KEYFRAME:
		var at: int = b.decode_u32(1) if b[0] == Protocol.SNAPSHOT else KeyframeCodec.tick_of(b)
		var _a: bool = _marks.push_back(at)
		var _b: bool = _marks.push_back(released_bytes)
	inner.send(_conn[i], _channel[i], b, Protocol.CHANNEL_MODE[_channel[i]] == Protocol.ChannelMode.RELIABLE_ORDERED)


func _pace() -> void:
	if tick % STRIDE_PERIOD == 0:
		stride = 1 if buffered_bytes <= cap_bytes else \
				clampi(ceili(float(buffered_bytes) / float(cap_bytes)), MIN_STRIDE, MAX_STRIDE)
	if buffered_bytes > cap_bytes * PAUSE_FACTOR:
		paused = true
	elif paused and buffered_bytes <= cap_bytes:
		paused = false
		_resumed = true
