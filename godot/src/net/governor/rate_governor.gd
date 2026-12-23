class_name RateGovernor extends RefCounted
## Per-client bandwidth governor (04 s4.2; NET-09). The server calls observe() (or account()) once per tick, after
## sending, and apply() before the next Interest.assign. The rate is the bytes of the last 30 ticks. The level rises
## when every 1 s window of a 2 s span is over 32 KB/s (REDUCED) or 40 KB/s (CRITICAL), or at once on a backlogged
## WebSocket; it returns to NORMAL after the 1 s rate has read under 24 KB/s for 5 s (150 ticks). A burst inside one tick
## lies in at most 30 windows, so a single KEYFRAME never trips it.

enum Level { NORMAL, REDUCED, CRITICAL }            # append-only

const TICK_HZ: int = 30
const WINDOW_TICKS: int = TICK_HZ                   # 1 s, so the window's byte sum is its rate in B/s
const DROP_SPAN_TICKS: int = 2 * TICK_HZ
const RECOVER_SPAN_TICKS: int = 5 * TICK_HZ
const REDUCE_BPS: int = 32000
const CRITICAL_BPS: int = 40000
const RECOVER_BPS: int = 24000
const RTT_GROWTH_MS: int = 400
const B_PERIOD_REDUCED: int = 3                     # 10 Hz
const C_PERIOD_REDUCED: int = 30                    # 1 Hz
const A_CAP_CRITICAL: int = 24
const _DROP_WINDOWS: int = DROP_SPAN_TICKS - WINDOW_TICKS + 1         # consecutive windows covering the span
const _RECOVER_WINDOWS: int = RECOVER_SPAN_TICKS                       # a lower bound: 5 s of under-budget readings

var level: int = Level.NORMAL
var peak_level: int = Level.NORMAL
var drops: int = 0                                  # times the level rose
var reduced_ticks: int = 0
var critical_ticks: int = 0
var bytes_total: int = 0
var packets_total: int = 0
var loss_estimate: float = 0.0
var _ring: PackedInt32Array = PackedInt32Array()
var _head: int = 0
var _sum: int = 0
var _over: int = 0
var _critical: int = 0
var _under: int = 0
var _rtt_base: int = 0
var _backlogged: bool = false


func _init() -> void:
	var e: int = _ring.resize(WINDOW_TICKS)
	assert(e == OK)


## Drains the link's counters and accounts one tick; a WebSocket link also reports RTT and congestion.
func observe(transport: Transport, conn: int) -> int:
	var s: TransportStats = transport.stats(conn)
	bytes_total += s.bytes_out
	packets_total += s.packets_out
	loss_estimate = s.loss_estimate
	var ws: WebSocketTransport = transport as WebSocketTransport
	if ws != null:
		link_state(ws.rtt_ms(conn), ws.is_congested(conn))
	return account(s.bytes_out)


func account(bytes_out: int) -> int:
	_sum += bytes_out - _ring[_head]
	_ring[_head] = bytes_out
	_head = (_head + 1) % WINDOW_TICKS
	_over = _over + 1 if _sum > REDUCE_BPS else 0
	_critical = _critical + 1 if _sum > CRITICAL_BPS else 0
	_under = _under + 1 if _sum < RECOVER_BPS and not _backlogged else 0
	var want: int = Level.NORMAL
	if _critical >= _DROP_WINDOWS:
		want = Level.CRITICAL
	elif _over >= _DROP_WINDOWS or _backlogged:
		want = Level.REDUCED
	if want > level:
		level = want
		peak_level = maxi(peak_level, level)
		drops += 1
	elif level != Level.NORMAL and _under >= _RECOVER_WINDOWS:
		level = Level.NORMAL
	reduced_ticks += 1 if level == Level.REDUCED else 0
	critical_ticks += 1 if level == Level.CRITICAL else 0
	return level


func link_state(rtt_ms: int, congested: bool) -> void:
	if rtt_ms > 0 and (_rtt_base == 0 or rtt_ms < _rtt_base):
		_rtt_base = rtt_ms
	_backlogged = congested or (rtt_ms > 0 and rtt_ms - _rtt_base > RTT_GROWTH_MS)


func rate_bps() -> int:
	return _sum


## Sets the level's knobs; the governor is their only writer.
func apply(client: InterestClient, audience: EventAudience = null) -> void:
	var slowed: bool = level != Level.NORMAL
	client.a_cap = A_CAP_CRITICAL if level == Level.CRITICAL else InterestClient.A_CAP
	client.b_period = B_PERIOD_REDUCED if slowed else InterestClient.B_PERIOD
	client.c_period = C_PERIOD_REDUCED if slowed else InterestClient.C_PERIOD
	if audience != null:
		audience.resend_shots = level != Level.CRITICAL


func reset() -> void:
	_ring.fill(0)
	_head = 0
	_sum = 0
	_over = 0
	_critical = 0
	_under = 0
	_rtt_base = 0
	_backlogged = false
	level = Level.NORMAL
	peak_level = Level.NORMAL
	drops = 0
	reduced_ticks = 0
	critical_ticks = 0
	bytes_total = 0
	packets_total = 0
	loss_estimate = 0.0
