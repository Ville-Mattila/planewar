class_name ClientReconnect extends RefCounted
## The client's retry loop (04 s5.7; NET-20), driven by `ClientSession.tick` while RECONNECTING: every RETRY_MS a new
## transport from `connectors` (in turn: the same transport first, then the fallback, ENet -> WebSocket) is attached and
## the session says HELLO with its session id and secret. A connected attempt waits HELLO_WAIT_MS for its WELCOME before
## the next one, so an accepted secret is not abandoned in flight. After WINDOW_MS without reaching PLAYING the session
## ENDs. Without connectors the session stays RECONNECTING until the window ends.

const RETRY_MS: float = 2000.0
const HELLO_WAIT_MS: float = 5000.0
const WINDOW_MS: float = 120000.0

var connectors: Array[Callable] = []        ## each () -> Transport, or null when it cannot try now
var attempts: int = 0                       ## connector calls in the current outage
var used: int = -1                          ## index of the connector of the latest transport, -1 none (> 0: fallback)
var lost_ms: float = -1.0                   ## session time the outage began, -1 none
var _next_ms: float = 0.0
var _greeted: bool = false                  ## a HELLO has left at least once


func step(s: ClientSession) -> void:
	if s.state == ClientSession.State.PLAYING:
		if lost_ms >= 0.0:
			if s.prediction.state == Prediction.State.SUSPENDED:
				s.prediction.state = Prediction.State.NONE   # no POSSESS_ACK came with the join (a later one still seeds)
		lost_ms = -1.0
		return
	if s.state == ClientSession.State.ENDED or (lost_ms < 0.0 and s.state != ClientSession.State.RECONNECTING):
		return
	var now: float = s.now_ms()
	if lost_ms < 0.0:
		lost_ms = now
		attempts = 0
		_next_ms = now
	if now - lost_ms >= WINDOW_MS:
		s.leave()
		return
	if s.state != ClientSession.State.RECONNECTING or connectors.is_empty() or now < _next_ms:
		return
	var k: int = attempts % connectors.size()
	var t: Transport = connectors[k].call()
	attempts += 1
	_next_ms = now + RETRY_MS
	if t != null:
		used = k
		s.attach(t)


## A link lost before the first WELCOME is retried too (R0 A-194), when a HELLO had left and there is a way back.
func can_retry() -> bool:
	return _greeted and not connectors.is_empty()


## The attached transport connected and HELLO left.
func note_connected(now_ms: float) -> void:
	_greeted = true
	if lost_ms >= 0.0:
		_next_ms = now_ms + HELLO_WAIT_MS
