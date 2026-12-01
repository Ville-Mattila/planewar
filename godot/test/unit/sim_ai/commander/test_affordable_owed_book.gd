extends GdUnitTestSuite
## AI-52 round 2 (R0 B.34 A-169 + the Architect ruling on PR #229): `OpeningBook.think` against a real `CommanderHost` on a
## real world. `affordable` reads `stockpile - team_owed`, less the cost of every build / produce the host had ACCEPTED earlier
## in the SAME think (such a command sits in the intake until the next tick, `team_owed` cannot price it); the next
## `bind_think` drops that deduction. A refused command deducts nothing. A QUEUED site of a teammate holds a step PENDING
## (not stalled) until the pool covers it. Pools are set below a multiple of a price so income over a few ticks cannot decide.

const HZ: int = Ai23Kit.HZ

var _w: SimWorld
var _cb: CommanderBrain
var _run: BookRun


func _book(steps: Array) -> OpeningBook:
	var errs: Array[String] = []
	var b: OpeningBook = OpeningBook.compile({"id": "t_book", "doctrine": "vanguard", "steps": steps}, Ai23Kit.content(), errs)
	assert_array(errs).is_empty()
	return b


func _solar(n: int) -> Array:
	var out: Array = []
	for _i: int in n:
		out.append({"def": "solar_array", "near": "core", "do": "build"})
	return out


func _setup(steps: Array, teammate: bool = false, drive: bool = true) -> void:
	_w = Ai23Kit.world(52, &"cradle", false)
	if teammate:
		_w.add_player(1, 0, &"vanguard", PlayerTable.KIND_HUMAN)
	_cb = Ai23Kit.commander(&"cradle", [_book(steps)])
	if drive:
		var _d: AiDriver = Ai23Kit.driver(_w, _cb, [0])
	else:
		var d: AiDriver = Ai14Kit.driver(_w, true, 3)
		d.set_brain(15, _cb, true)


func _pool(ore: int, ice: int) -> void:
	var st: Vector3 = _w.view().stockpile(0)
	if int(st.x) > ore:
		assert_bool(_w.economy().economy.try_spend(0, int(st.x) - ore, 0)).is_true()
	elif int(st.x) < ore:
		_w.economy().economy.credit(0, ore - int(st.x), 0)
	if int(st.y) > ice:
		assert_bool(_w.economy().economy.try_spend(0, 0, int(st.y) - ice)).is_true()
	assert_float(_w.view().stockpile(0).x).is_equal_approx(float(ore), 1.0)


func _step(n: int = 1) -> void:
	for _i: int in n:
		_w.step()
		var _e: Array[SimEvent] = _w.drain_events()


# Steps until the Commander has issued a command (its first think with funds), at most `max_ticks`.
func _until_commands(max_ticks: int = 120) -> void:
	for _i: int in max_ticks:
		_step()
		if _cb.host.st_cmds > 0:
			break
	_run = _cb.run_of(0)
	assert_object(_run).is_not_null()


func _queue_site(slot: int, id: StringName, dir: Vector3) -> void:
	var cell: int = Sphere.cell_of(dir.normalized(), Sphere.GRID_BUILD)
	var s: int = EntityId.slot(_w.economy().build.stamp(slot, Ai23Kit.def(id), cell, 0, false))
	assert_int(s).is_greater(0)
	_w.economy().construction.enrol(s)


func _hangar() -> void:
	var cell: int = Sphere.cell_of(Vector3(0.3, 0.2, 0.9).normalized(), Sphere.GRID_BUILD)
	assert_int(EntityId.slot(_w.economy().build.stamp(0, Ai23Kit.def(&"hangar"), cell, 0, true))).is_greater(0)


func test_a_build_accepted_in_a_think_holds_the_next_costed_step_in_the_same_think() -> void:
	_setup(_solar(2))
	_pool(130, 0)   # one Solar Array (100 Ore) fits, two do not
	_until_commands()
	assert_int(_cb.host.st_accepted).is_equal(1)
	assert_int(_run.outcome[0]).is_equal(BookRun.DONE)
	assert_int(_run.outcome[1]).is_equal(BookRun.PENDING)
	assert_int(_run.cursor).is_equal(1)


func test_a_pool_of_two_builds_closes_two_steps_in_one_think_and_holds_the_third() -> void:
	_setup(_solar(3))
	_pool(230, 0)
	_until_commands()
	assert_int(_cb.host.st_accepted).is_equal(2)
	assert_int(_run.outcome[0]).is_equal(BookRun.DONE)
	assert_int(_run.outcome[1]).is_equal(BookRun.DONE)
	assert_int(_run.outcome[2]).is_equal(BookRun.PENDING)


func test_the_deduction_does_not_survive_the_next_bind_think() -> void:
	_setup(_solar(2))
	_pool(130, 0)
	_until_commands()
	_step(2)   # the site is applied (QUEUED or charged); team_owed now prices it
	_cb.host.bind_think(_w.view(), null, null, 0, 0, 3, PackedInt32Array())
	var sp: Vector3 = _w.view().stockpile(0)
	var owed: Vector2 = _w.view().team_owed(0)
	assert_float(_cb.host._ore).is_equal(sp.x - owed.x)
	assert_float(_cb.host._ice).is_equal(sp.y - owed.y)


func test_a_refused_build_deducts_nothing() -> void:
	_setup(_solar(1), false, false)
	_pool(300, 0)
	_step(40)   # Perception of the team is filled
	_cb.think_bot(0, 1, 40, _w.view(), CommandSink.new())   # an unbound sink refuses everything
	var sp: Vector3 = _w.view().stockpile(0)
	var owed: Vector2 = _w.view().team_owed(0)
	assert_int(_cb.host.st_cmds).is_greater(0)
	assert_int(_cb.host.st_accepted).is_equal(0)
	assert_float(_cb.host._ore).is_equal(sp.x - owed.x)


func test_an_ice_decided_produce_with_a_count_deducts_count_times_the_price() -> void:
	_setup([{"def": "bomber", "n": 2, "do": "produce"}, {"def": "bomber", "n": 1, "do": "produce"}])
	_hangar()   # the Bomber's tech
	_pool(1400, 120)   # Ore covers three Bombers; Ice (50 each) covers two, not three
	assert_float(_w.view().stockpile(0).x).is_greater(1349.0)
	_until_commands()
	assert_int(_run.outcome[0]).is_equal(BookRun.DONE)
	assert_int(_run.outcome[1]).is_equal(BookRun.PENDING)   # 120 - 2 x 50 = 20 < 50


func test_a_teammates_queued_site_holds_a_book_step_pending_without_a_stall_until_ore_covers_it() -> void:
	_setup(_solar(1), true)
	_pool(300, 0)   # one Solar Array fits on hand; the teammate's Outpost (450) does not start, and owes
	_queue_site(1, &"outpost", Vector3(0.0, 1.0, 0.0))
	var held: int = 0
	var limit: int = int(Ai23Kit.params().stall_s * float(HZ)) + 3 * HZ
	for _t: int in limit:
		_step()
		var run: BookRun = _cb.run_of(0)
		if _w.view().team_owed(0).x <= 0.0:
			break
		if run == null:
			continue   # the first think registers the run
		assert_int(run.outcome[0]).is_equal(BookRun.PENDING)
		assert_int(run.due_tick).is_equal(-1)   # a wait for funds is never a stall
		held += 1
	assert_int(held).is_greater(HZ)   # it was held through several thinks
	var run2: BookRun = _cb.run_of(0)
	assert_int(run2.outcome[0]).is_not_equal(BookRun.SKIPPED_STALL)
	_pool(1500, 0)   # Ore now covers the site and the step: the site starts, the step is released
	for _t: int in 6 * HZ:
		_step()
		if run2.outcome[0] == BookRun.DONE:
			break
	assert_int(run2.outcome[0]).is_equal(BookRun.DONE)


func test_a_teammates_queued_site_owing_ice_holds_an_ice_priced_step_pending() -> void:
	_setup([{"def": "bomber", "n": 1, "do": "produce"}], true)
	_hangar()
	_pool(1100, 60)   # Ore covers the Reactor site (400) and a Bomber (450); the Reactor's 150 Ice is out of reach, so it stays QUEUED
	_queue_site(1, &"reactor", Vector3(0.0, 1.0, 0.0))
	assert_float(_w.view().team_owed(0).y).is_greater(0.0)
	_step(2 * HZ + 5)   # thinks happen; the step needs 50 Ice and 60 - 150 < 50
	var run: BookRun = _cb.run_of(0)
	assert_int(run.outcome[0]).is_equal(BookRun.PENDING)
	assert_int(run.due_tick).is_equal(-1)
