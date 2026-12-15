extends GdUnitTestSuite
## AI-25 contract EC2 (round 1, commit 0a402e0): the production roster comes before expansion. An Expansion start needs
## the team's free Ore after the Outpost's cost to stay >= `roster_reserve_ore` (`_spare`); a running Outpost job (MOVE
## or PRESENCE) answers FUNDS, so the rules behind it (Pads) do not spend its Ore; the build itself is DONE and frees
## it. The rule helpers are driven directly on a stub host (no world): the decision, not the sim, is under test.

const HZ: int = 30
const SLOT: int = 2


class StubHost extends CommanderHost:
	var order_out: int = OpeningBook.Out.DONE
	var present: bool = false
	var can_pay: bool = true
	var build_out: int = OpeningBook.Out.DONE
	var orders: int = 0
	var builds: int = 0

	func presence(_tok: SiteToken, _def_id: int) -> bool:
		return present

	func affordable(_kind: int, _def_id: int, _n: int) -> bool:
		return can_pay

	func order(_kind: int, _classes: PackedInt32Array, _tok: SiteToken) -> int:
		orders += 1
		return order_out

	func build(_def_id: int, _tok: SiteToken, _k: int, _issued: int) -> int:
		builds += 1
		return build_out


func _def(id: StringName) -> int:
	return int(Ai16Kit.content().entity_index[id])


func _economy() -> EconomyManager:
	var c: ContentSet = Ai16Kit.content()
	var ep: EconomyParams = EconomyParams.from_dict(c.bot_blocks["economy"], c, HZ)
	return EconomyManager.new(ep, c, Ai23Kit.sites(), Ai23Kit.planner(), Ai23Kit.params(), HZ)


func _host() -> StubHost:
	return StubHost.new(Ai16Kit.content(), Ai23Kit.params(), Ai23Kit.planner(), HZ)


func _run() -> BookRun:
	var errs: Array[String] = []
	var b: OpeningBook = OpeningBook.compile({"id": "t_book", "doctrine": "vanguard", "steps": [
		{"do": "produce", "def": "dart", "n": 1},
		{"do": "order", "kind": "move", "unit": "dart|scout", "to": "contested_field", "when": "t>=300"},
		{"do": "build", "def": "outpost", "near": "contested_field", "when": "presence"}]}, Ai23Kit.content(), errs)
	assert_array(errs).is_empty()
	var run: BookRun = BookRun.new(b)
	run.finish(BookRun.DONE)                                                    # the produce ran; the pair is pending
	run.done = true
	return run


func test_an_expansion_start_leaves_the_roster_reserve() -> void:
	var e: EconomyManager = _economy()
	var outpost: int = _def(&"outpost")
	var need: float = 450.0 + e.prm.roster_reserve_ore                    # the Outpost's Ore + the roster's share
	assert_float(e.prm.roster_reserve_ore).is_equal_approx(300.0, 1e-6)
	e._free = Vector2(need - 1.0, 1000.0)
	assert_bool(e._spare(outpost)).is_false()
	e._free = Vector2(need, 1000.0)
	assert_bool(e._spare(outpost)).is_true()
	e.prm.roster_reserve_ore = 0.0
	e._free = Vector2(450.0, 1000.0)
	assert_bool(e._spare(outpost)).is_true()                              # no reserve: the cost alone
	e._free = Vector2(449.0, 1000.0)
	assert_bool(e._spare(outpost)).is_false()


func test_a_running_outpost_job_holds_its_ore_until_it_builds() -> void:
	var e: EconomyManager = _economy()
	var run: BookRun = _run()
	var h: StubHost = _host()
	e.expansion.capture(SLOT, run)
	assert_int(e.expansion.pair_of(SLOT)).is_equal(1)
	e.expansion.start(SLOT, ExpansionJob.SRC_BOOK, 9000)
	assert_int(e._job(SLOT, 9000, run, h)).is_equal(EconomyManager.DONE)          # the move went out
	assert_int(e.expansion.phase_of(SLOT)).is_equal(ExpansionJob.Phase.PRESENCE)
	assert_int(e._job(SLOT, 9030, run, h)).is_equal(EconomyManager.FUNDS)         # waits for presence: holds the Ore
	h.present = true
	h.can_pay = false
	assert_int(e._job(SLOT, 9060, run, h)).is_equal(EconomyManager.FUNDS)         # present, the cost not there yet
	assert_int(h.builds).is_equal(0)
	h.can_pay = true
	assert_int(e._job(SLOT, 9090, run, h)).is_equal(EconomyManager.DONE)          # the Outpost BUILD: the hold ends
	assert_int(h.builds).is_equal(1)
	assert_int(e.expansion.phase_of(SLOT)).is_equal(ExpansionJob.Phase.IDLE)
	assert_int(e._job(SLOT, 9120, run, h)).is_equal(EconomyManager.NONE)          # idle: nothing held


func test_a_move_that_waits_holds_and_a_refused_one_lets_go() -> void:
	var e: EconomyManager = _economy()
	var run: BookRun = _run()
	var h: StubHost = _host()
	e.expansion.capture(SLOT, run)
	e.expansion.start(SLOT, ExpansionJob.SRC_BOOK, 9000)
	h.order_out = OpeningBook.Out.WAIT                                              # no free unit this think
	assert_int(e._job(SLOT, 9000, run, h)).is_equal(EconomyManager.FUNDS)
	assert_int(e.expansion.phase_of(SLOT)).is_equal(ExpansionJob.Phase.MOVE)
	h.order_out = OpeningBook.Out.FAIL                                              # the sim refuses: the job drops
	assert_int(e._job(SLOT, 9030, run, h)).is_equal(EconomyManager.NONE)
	assert_int(e.expansion.phase_of(SLOT)).is_equal(ExpansionJob.Phase.IDLE)
