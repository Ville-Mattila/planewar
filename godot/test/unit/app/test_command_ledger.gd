extends GdUnitTestSuite
## APP-05: every command sent online has one outcome: accepted, refused with its reason, or no answer. The server answers
## only refusals (and possession), so "accepted" means a snapshot newer than the command's round trip arrived without one.

const PRODUCE: int = Command.Kind.PRODUCE
const RTT: int = 2

var _got: Array[Vector3i] = []   ## (seq, outcome, code)
var _ledger: CommandLedger = null


func before_test() -> void:
	_got.clear()
	_ledger = CommandLedger.new()
	var _c: int = _ledger.answered.connect(func(seq: int, _kind: int, outcome: int, code: int, _detail: int) -> void:
		_got.append(Vector3i(seq, outcome, code)))


func _observe(results: Array[Vector3i], server_tick: int, dt: float = 0.033) -> void:
	_ledger.observe(results, server_tick, RTT, dt)


func test_silence_is_accepted_only_after_the_round_trip() -> void:
	_ledger.sent(7, PRODUCE, 100)
	_observe([], 100 + RTT + CommandLedger.SETTLE_TICKS - 1)
	assert_array(_got).is_empty()
	_observe([], 100 + RTT + CommandLedger.SETTLE_TICKS)
	_observe([], 200)
	assert_array(_got).contains_exactly([Vector3i(7, CommandLedger.Outcome.ACCEPTED, CommandResult.Code.ACCEPTED)])
	assert_int(_ledger.open_count()).is_equal(0)


func test_every_refusal_of_one_tick_is_reported_and_an_explicit_accept_settles() -> void:
	for seq: int in [1, 2, 3] as Array[int]:
		_ledger.sent(seq, PRODUCE, 10)
	var cap: int = CommandResult.Code.REJECTED_CAP
	_observe([Vector3i(1, cap, 0), Vector3i(2, cap, 0), Vector3i(3, CommandResult.Code.ACCEPTED, 0)], 11)
	assert_array(_got).contains_exactly([Vector3i(1, CommandLedger.Outcome.REFUSED, cap),
			Vector3i(2, CommandLedger.Outcome.REFUSED, cap), Vector3i(3, CommandLedger.Outcome.ACCEPTED, 0)])


func test_a_stalled_link_is_no_answer_and_a_late_refusal_corrects() -> void:
	_ledger.sent(4, PRODUCE, 10)
	for _i: int in ceili(CommandLedger.WAIT_S / 0.1) + 1:
		_observe([], 10, 0.1)
	assert_array(_got).contains_exactly([Vector3i(4, CommandLedger.Outcome.NO_ANSWER, 0)])
	_got.clear()
	var cost: int = CommandResult.Code.REJECTED_COST
	_observe([Vector3i(4, cost, 0)], 10)
	assert_array(_got).contains_exactly([Vector3i(4, CommandLedger.Outcome.REFUSED, cost)])


func test_drop_answers_everything_open() -> void:
	_ledger.sent(1, PRODUCE, 0)
	_ledger.sent(2, PRODUCE, 0)
	_ledger.drop()
	assert_int(_got.size()).is_equal(2)
	assert_int(_got[1].y).is_equal(CommandLedger.Outcome.NO_ANSWER)
