extends GdUnitTestSuite
## AI-28 (05 s7.8, R0 C2-13): the CommandGovernor of the Commander bot. The bucket (capacity = max_commands_per_think, refill
## max_commands_per_min), the sliding 60 s window (the promise itself), the dedupe window (ACCEPTED ORDER / BUILD / SET_RALLY
## only), the human-order lock and possession filter, S4 bytes. The numbers are the shipped tier rows (R0 A-182).

const HZ: int = 30
const MIN: int = 60 * HZ
const EASY: int = 0
const BRUTAL: int = 3
const ME: int = 0
const HUMAN: int = 1

var _p: GovernorParams
var _g: CommandGovernor
var _view: LockView = LockView.new()


# A SimView with settable possession and head orders.
class LockView extends SimView:
	var possessed: PackedInt32Array = PackedInt32Array()
	var head: OrderSpec = null

	func possessor(id: int) -> int:
		return 0 if possessed.has(id) else -1

	func order_head(_id: int) -> OrderSpec:
		return head


func before_test() -> void:
	var c: ContentSet = Ai23Kit.content()
	_p = GovernorParams.from_content(c, Ai23Kit.params())
	_g = CommandGovernor.new(_p)
	_view = LockView.new()


func _move(ids: Array, x: float) -> Command:
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.MOVE)
	spec.point = Vector3(x, 0.0, 6000.0)
	return Command.order(ME, PackedInt32Array(ids), spec)


func _produce() -> Command:
	return Command.produce(ME, 9, 3, 1)


func test_params_are_the_tier_rows_and_dedupe_ten_seconds() -> void:
	assert_array(Array(_p.rate_per_min)).contains_exactly([20, 40, 80, 150])
	assert_array(Array(_p.cap_per_think)).contains_exactly([2, 3, 5, 8])
	assert_array(Array(_p.lock_ticks)).contains_exactly([60 * HZ, 60 * HZ, 60 * HZ, 60 * HZ])
	assert_int(_p.dedupe_ticks).is_equal(10 * HZ)
	assert_int(_p.max_rate).is_equal(150)


func test_params_are_null_when_a_tier_row_is_missing() -> void:
	var c: ContentSet = Ai23Kit.content()
	var saved: Array[BotProfileDef] = c.bot_profiles.duplicate()
	c.bot_profiles.remove_at(3)
	var p: GovernorParams = GovernorParams.from_content(c, Ai23Kit.params())
	c.bot_profiles.assign(saved)
	assert_object(p).is_null()


func test_a_first_grant_is_the_capacity_and_each_tier_refills_at_its_rate() -> void:
	for t: int in 4:
		var g: CommandGovernor = CommandGovernor.new(_p)
		assert_int(g.grant(ME, t, 0)).is_equal(_p.cap_per_think[t])
		for _i: int in _p.cap_per_think[t]:
			assert_int(g.admit(ME, _move([100 + _i], float(_i)), 0, _view)).is_equal(CommandGovernor.Verdict.PASS)
		assert_int(g.grant(ME, t, 0)).is_equal(0)
		# one command costs 60 x HZ / rate ticks of refill
		var one: int = ceili(float(MIN) / float(_p.rate_per_min[t]))
		assert_int(g.grant(ME, t, one - 1)).is_equal(0)
		assert_int(g.grant(ME, t, one)).is_equal(1)


func test_easy_sustains_one_command_per_think_and_never_twenty_one_a_minute() -> void:
	var worst: int = _drive(EASY, 90, 10 * MIN)
	assert_int(worst).override_failure_message("Easy peaked at %d commands in a 60 s window" % worst).is_less_equal(20)
	assert_int(worst).override_failure_message("the cap never bound").is_greater_equal(19)


func test_every_tier_holds_its_promise_when_it_asks_for_everything_every_think() -> void:
	for t: int in 4:
		var worst: int = _drive(t, 90 if t == EASY else 30, 6 * MIN)
		assert_int(worst).override_failure_message("tier %d peaked at %d" % [t, worst]).is_less_equal(_p.rate_per_min[t])


# A bot of tier `t` that thinks every `period` ticks and asks for its whole grant (distinct orders); returns the most
# commands any 60 s sliding window held.
func _drive(t: int, period: int, ticks: int) -> int:
	var g: CommandGovernor = CommandGovernor.new(_p)
	var at: PackedInt32Array = PackedInt32Array()
	var k: int = 0
	for tick: int in range(0, ticks, period):
		for _i: int in g.grant(ME, t, tick):
			k += 1
			if g.admit(ME, _move([1000 + k], float(k)), tick, _view) == CommandGovernor.Verdict.PASS:
				at.append(tick)
	var worst: int = 0
	var lo: int = 0
	for hi: int in at.size():
		while at[hi] - at[lo] >= MIN:
			lo += 1
		worst = maxi(worst, hi - lo + 1)
	return worst


func test_the_window_alone_refuses_a_burst_the_bucket_would_allow() -> void:
	# Easy: capacity 2 + 1 refill per 3 s would put 21 commands inside one minute; the window stops the 21st
	var passed: int = 0
	for tick: int in range(0, MIN, 90):
		for i: int in 3:
			if _g.admit(ME, _move([200 + passed + i], float(tick + i)), tick, _view) == CommandGovernor.Verdict.PASS:
				passed += 1
		var _n: int = _g.grant(ME, EASY, tick)
	assert_int(passed).is_less_equal(20)


func test_dedupe_drops_an_accepted_repeat_for_ten_seconds_only() -> void:
	var tick: int = 0
	var _n: int = _g.grant(ME, BRUTAL, tick)
	var cmd: Command = _move([7], 1.0)
	assert_int(_g.admit(ME, cmd, tick, _view)).is_equal(CommandGovernor.Verdict.PASS)
	assert_int(_g.admit(ME, _move([7], 1.0), tick, _view)).override_failure_message("not ACCEPTED yet: not recorded").is_equal(CommandGovernor.Verdict.PASS)
	_g.accepted(ME, cmd, tick)
	tick += 10 * HZ - 1
	var _m: int = _g.grant(ME, BRUTAL, tick)
	assert_int(_g.admit(ME, _move([7], 1.0), tick, _view)).is_equal(CommandGovernor.Verdict.DEDUPED)
	assert_int(_g.admit(ME, _move([7], 2.0), tick, _view)).override_failure_message("another point is another command").is_equal(CommandGovernor.Verdict.PASS)
	assert_int(_g.admit(ME, _move([8], 1.0), tick, _view)).override_failure_message("another entity").is_equal(CommandGovernor.Verdict.PASS)
	tick += 1
	var _k: int = _g.grant(ME, BRUTAL, tick)
	assert_int(_g.admit(ME, _move([7], 1.0), tick, _view)).is_equal(CommandGovernor.Verdict.PASS)
	assert_int(_g.st_deduped).is_equal(1)


func test_a_dropped_command_costs_no_token() -> void:
	var _n: int = _g.grant(ME, EASY, 0)
	var cmd: Command = _move([7], 1.0)
	assert_int(_g.admit(ME, cmd, 0, _view)).is_equal(CommandGovernor.Verdict.PASS)
	_g.accepted(ME, cmd, 0)
	assert_int(_g.admit(ME, _move([7], 1.0), 0, _view)).is_equal(CommandGovernor.Verdict.DEDUPED)
	assert_int(_g.grant(ME, EASY, 0)).is_equal(1)   # capacity 2, one spent


func test_production_is_not_deduplicated() -> void:
	var _n: int = _g.grant(ME, BRUTAL, 0)
	for _i: int in 3:
		var c: Command = _produce()
		assert_int(_g.admit(ME, c, 0, _view)).is_equal(CommandGovernor.Verdict.PASS)
		_g.accepted(ME, c, 0)
	assert_int(_g.st_deduped).is_equal(0)


func test_an_order_on_a_possessed_unit_is_dropped() -> void:
	var _n: int = _g.grant(ME, BRUTAL, 0)
	_view.possessed.append(33)
	assert_int(_g.admit(ME, _move([32, 33], 1.0), 0, _view)).is_equal(CommandGovernor.Verdict.LOCKED)
	assert_int(_g.admit(ME, _move([32], 1.0), 0, _view)).is_equal(CommandGovernor.Verdict.PASS)


func test_sc27_a_humans_order_locks_the_unit_for_sixty_seconds() -> void:
	var h: OrderSpec = OrderSpec.make(OrderSpec.Kind.HOLD)
	h.issuer = HUMAN
	h.issue_tick = 100
	_view.head = h
	var tick: int = 100 + 60 * HZ - 1
	var _n: int = _g.grant(ME, BRUTAL, tick)
	assert_int(_g.admit(ME, _move([5], 1.0), tick, _view)).is_equal(CommandGovernor.Verdict.LOCKED)
	assert_int(_g.st_locked).is_equal(1)
	tick += 1
	var _m: int = _g.grant(ME, BRUTAL, tick)
	assert_int(_g.admit(ME, _move([5], 1.0), tick, _view)).is_equal(CommandGovernor.Verdict.PASS)
	h.issuer = ME   # its own earlier order, or the sim's (-1), never locks
	h.issue_tick = tick
	assert_int(_g.admit(ME, _move([6], 1.0), tick, _view)).is_equal(CommandGovernor.Verdict.PASS)
	h.issuer = -1
	assert_int(_g.admit(ME, _move([6], 2.0), tick, _view)).is_equal(CommandGovernor.Verdict.PASS)


func test_a_locked_command_costs_no_token() -> void:
	var h: OrderSpec = OrderSpec.make(OrderSpec.Kind.HOLD)
	h.issuer = HUMAN
	h.issue_tick = 0
	_view.head = h
	var _n: int = _g.grant(ME, EASY, 0)
	assert_int(_g.admit(ME, _move([5], 1.0), 0, _view)).is_equal(CommandGovernor.Verdict.LOCKED)
	assert_int(_g.grant(ME, EASY, 0)).is_equal(2)


func test_slots_are_independent_and_a_tier_change_restarts_the_bucket() -> void:
	var _a: int = _g.grant(0, EASY, 0)
	var _b: int = _g.grant(2, EASY, 0)
	assert_int(_g.admit(0, _move([1], 1.0), 0, _view)).is_equal(CommandGovernor.Verdict.PASS)
	assert_int(_g.grant(2, EASY, 0)).is_equal(2)
	assert_int(_g.grant(0, BRUTAL, 0)).is_equal(8)


func test_serialize_round_trips_and_the_restored_gate_decides_alike() -> void:
	var tick: int = 0
	var made: Array[Command] = []
	for k: int in 12:
		tick = k * 40
		var _n: int = _g.grant(ME, 1, tick)
		var cmd: Command = _move([50 + k % 3], float(k % 4))
		if _g.admit(ME, cmd, tick, _view) == CommandGovernor.Verdict.PASS:
			_g.accepted(ME, cmd, tick)
		made.append(cmd)
	var bytes: PackedByteArray = _g.serialize()
	var r: CommandGovernor = CommandGovernor.new(_p)
	assert_bool(r.deserialize(bytes)).is_true()
	assert_array(Array(r.serialize())).is_equal(Array(bytes))
	for k: int in 40:
		tick += 25
		var cmd2: Command = _move([50 + k % 3], float(k % 5))
		assert_int(r.grant(ME, 1, tick)).is_equal(_g.grant(ME, 1, tick))
		assert_int(r.admit(ME, cmd2, tick, _view)).is_equal(_g.admit(ME, cmd2, tick, _view))


func test_deserialize_refuses_bad_bytes_and_empty_bytes_reset() -> void:
	var _n: int = _g.grant(ME, EASY, 0)
	var bytes: PackedByteArray = _g.serialize()
	var r: CommandGovernor = CommandGovernor.new(_p)
	var bad: PackedByteArray = bytes.duplicate()
	bad[0] = 99
	assert_bool(r.deserialize(bad)).is_false()
	assert_bool(r.deserialize(bytes.slice(0, bytes.size() - 3))).is_false()
	assert_bool(r.deserialize(PackedByteArray())).is_true()
	assert_int(r.grant(ME, EASY, 5)).is_equal(2)


# AI-28 perf note (05 s10 Commander row, 0.7 ms per slice): one think is `grant` plus at most `cap` x `admit`. Brutal's rings are
# the longest (150 entries); the worst `admit` is a dedupe scan over a full ring plus the FNV-1a of a 256-byte payload.
func test_admit_cost_is_a_few_microseconds() -> void:
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.MOVE)
	spec.point = Vector3(1.0, 2.0, 3.0)
	var ids: PackedInt32Array = PackedInt32Array()
	for i: int in 32:
		var _p: bool = ids.push_back(100 + i)
	var cmd: Command = Command.order(ME, ids, spec)
	var n: int = 6000
	var t0: int = Time.get_ticks_usec()
	var passed: int = 0
	for k: int in n:
		var tick: int = k * 5
		var _t: int = _g.grant(ME, BRUTAL, tick)
		if _g.admit(ME, cmd, tick, _view) == CommandGovernor.Verdict.PASS:
			passed += 1
			_g.accepted(ME, cmd, tick + 1)
	var per: float = float(Time.get_ticks_usec() - t0) / float(n)
	print("AI-28 perf: grant + admit + accepted of a 32-id ORDER, %d calls, %.2f us each (Brutal rings)" % [n, per])
	assert_int(passed).is_greater(0)
	assert_bool(PerfGate.check("test_command_governor.admit_us", per, 50.0, "05 s10 Commander row: the gate is a small share of 0.7 ms")).is_true()
