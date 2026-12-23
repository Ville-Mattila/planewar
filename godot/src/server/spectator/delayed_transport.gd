class_name DelayedTransport extends Transport
## The 04 s13.3 spectator delay (NET-26), one per delayed spectator link: it stands in for the link's Transport, so every
## message any code sends to that link waits `delay_ticks` session ticks, and a new sender cannot forget the delay. Only
## the ids in `IMMEDIATE` go out at once: WELCOME (the map must load; its tick is already delayed), REFUSE and
## ADMIN_NOTICE (the link closes before a delayed one could leave) and PONG (clock sync; its tick is already delayed).
## Held messages keep their send order. A SNAPSHOT is released on CH_EVENTS (reliable, ordered): the server cannot wait
## 10 s for an ack, so it takes each queued snapshot as received and deltas the next against it, which holds only when
## none is lost or overtakes the ENTITY_META / KEYFRAME it needs. The buffer is bounded: every queued byte but a
## KEYFRAME's spends a per-tick budget that `snapshot_due` reads, so snapshots give way to events and meta (never for
## more than about MAX_SKIP_TICKS, which keeps the delta baseline inside the client's 32-frame ring), and past MAX_BYTES
## `overflowed` is set and nothing more is kept (the session closes the link). Transport policy, not sim state: the numbers carry their 04 citation here (as `link_limits.gd`).

const MAX_BYTES: int = 240000               ## 04 NET-26: buffer <= 240 KB per spectator
const STREAM_BYTES_PER_TICK: int = 600      ## 18 KB/s: 180 KB over 300 ticks, leaving 60 KB for a join KEYFRAME
const BURST_TICKS: int = 4                  ## unspent budget carried over
const MAX_SKIP_TICKS: int = 8               ## the deepest overdraft: snapshots come back after this many ticks
const IMMEDIATE: PackedByteArray = [Protocol.WELCOME, Protocol.REFUSE, Protocol.ADMIN_NOTICE, Protocol.PONG]
const _COMPACT_AT: int = 256

var inner: Transport
var delay_ticks: int = 0
var tick: int = 0                           ## `advance` counts it, once per session tick
var buffered_bytes: int = 0
var peak_bytes: int = 0
var overflowed: bool = false
var _credit: int = STREAM_BYTES_PER_TICK * BURST_TICKS
var _due: PackedInt64Array = PackedInt64Array()
var _conn: PackedInt32Array = PackedInt32Array()
var _channel: PackedByteArray = PackedByteArray()
var _bytes: Array[PackedByteArray] = []
var _head: int = 0


func _init(p_inner: Transport, p_delay_ticks: int) -> void:
	inner = p_inner
	delay_ticks = maxi(p_delay_ticks, 0)


func send(conn: int, channel: int, bytes: PackedByteArray, reliable: bool) -> void:
	if bytes.is_empty():
		return
	if IMMEDIATE.has(bytes[0]):
		inner.send(conn, channel, bytes, reliable)
		return
	if overflowed or buffered_bytes + bytes.size() > MAX_BYTES:
		overflowed = true
		return
	var ch: int = channel
	if bytes[0] == Protocol.SNAPSHOT:
		ch = Protocol.CH_EVENTS
	if bytes[0] != Protocol.KEYFRAME:
		_credit = maxi(_credit - bytes.size(), -STREAM_BYTES_PER_TICK * MAX_SKIP_TICKS)
	buffered_bytes += bytes.size()
	peak_bytes = maxi(peak_bytes, buffered_bytes)
	var _a: bool = _due.push_back(tick + delay_ticks)
	var _b: bool = _conn.push_back(conn)
	var _c: bool = _channel.push_back(ch)
	_bytes.append(bytes)


## True when this tick's SNAPSHOT may be built. A skipped tick breaks nothing: the next one deltas the last one queued.
func snapshot_due() -> bool:
	return _credit > 0 and not overflowed


## Held messages.
func held() -> int:
	return _due.size() - _head


## Once per session tick, before anything is sent: releases what has waited `delay_ticks`, in send order.
func advance() -> void:
	tick += 1
	_credit = mini(_credit + STREAM_BYTES_PER_TICK, STREAM_BYTES_PER_TICK * BURST_TICKS)
	while _head < _due.size() and _due[_head] <= tick:
		var b: PackedByteArray = _bytes[_head]
		_bytes[_head] = PackedByteArray()
		buffered_bytes -= b.size()
		inner.send(_conn[_head], _channel[_head], b, Protocol.CHANNEL_MODE[_channel[_head]] == Protocol.ChannelMode.RELIABLE_ORDERED)
		_head += 1
	if _head >= _COMPACT_AT:
		_due = _due.slice(_head)
		_conn = _conn.slice(_head)
		_channel = _channel.slice(_head)
		_bytes = _bytes.slice(_head)
		_head = 0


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
