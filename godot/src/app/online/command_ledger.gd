class_name CommandLedger extends RefCounted
## APP-05: the one outcome of every command sent online. The server answers a refusal (and a possession command) only, so a
## command counts as accepted once a snapshot arrives that is newer than its round trip with no refusal before it; with no
## such snapshot within `WAIT_S` it got no answer. A refusal that arrives later still is reported, as the correction.

enum Outcome { ACCEPTED, REFUSED, NO_ANSWER }

signal answered(seq: int, kind: int, outcome: int, code: int, detail: int)

const SETTLE_TICKS: int = 3           ## server ticks past the round trip before silence means accepted
const WAIT_S: float = 3.0

var _sent_at: Dictionary[int, int] = {}    ## open seq -> newest server tick when it left
var _age: Dictionary[int, float] = {}
var _kinds: Dictionary[int, int] = {}      ## kept after the answer, for a late refusal


func sent(seq: int, kind: int, server_tick: int) -> void:
	if seq < 0:
		return
	_sent_at[seq] = server_tick
	_age[seq] = 0.0
	_kinds[seq] = kind


func open_count() -> int:
	return _sent_at.size()


## Once per client tick: this tick's COMMAND_RESULTs, the newest snapshot's server tick and the round trip in ticks.
func observe(results: Array[Vector3i], server_tick: int, rtt_ticks: int, dt: float) -> void:
	for r: Vector3i in results:
		var accepted: bool = r.y == CommandResult.Code.ACCEPTED
		if accepted and not _sent_at.has(r.x):
			continue
		_answer(r.x, Outcome.ACCEPTED if accepted else Outcome.REFUSED, r.y, r.z)
	if _sent_at.is_empty():
		return
	for seq: int in _sent_at.keys():
		_age[seq] += dt
		if server_tick >= _sent_at[seq] + rtt_ticks + SETTLE_TICKS:
			_answer(seq, Outcome.ACCEPTED, CommandResult.Code.ACCEPTED, 0)
		elif _age[seq] >= WAIT_S:
			_answer(seq, Outcome.NO_ANSWER, 0, 0)


## The link is gone: nothing open will be answered.
func drop() -> void:
	for seq: int in _sent_at.keys():
		_answer(seq, Outcome.NO_ANSWER, 0, 0)


func _answer(seq: int, outcome: Outcome, code: int, detail: int) -> void:
	var _a: bool = _sent_at.erase(seq)
	var _b: bool = _age.erase(seq)
	var kind: int = _kinds.get(seq, -1)
	answered.emit(seq, kind, outcome, code, detail)
