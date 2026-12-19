extends GdUnitTestSuite
## AI-28 (05 s11.2): SC-27 bot_respects_human_lock with the CommandGovernor on the bot (test_sc_possession.gd runs it on the
## stand-in cap): a bot-owned Dart, a human teammate's HOLD on it, a book step that wants a Dart: no command from the bot reaches
## the Dart for 60 s, then the pending step takes it. The second case drives the governor's own filter: the book's unit pick
## is made to ignore the lock, and the governor still holds the command back (counted in `st_locked`).

const HZ: int = Ai23Kit.HZ


func _book() -> OpeningBook:
	var errs: Array[String] = []
	var b: OpeningBook = OpeningBook.compile({"id": "sc27_raid", "doctrine": "vanguard",
		"steps": [{"do": "order", "kind": "move", "unit": "dart", "to": "contested_field"}]}, Ai23Kit.content(), errs)
	assert_object(b).is_not_null()
	return b


func _world() -> SimWorld:
	var w: SimWorld = Ai23Kit.world(27, &"cradle", false)
	w.add_player(1, 0, &"vanguard", PlayerTable.KIND_HUMAN)
	return w


# One bot Dart at home under the human's HOLD (or none); the governed bot of slot 0 at tier `tier`.
func _setup(w: SimWorld, human: bool, tier: int) -> Array:
	var home: Vector3 = Ai23Kit.sites().slot_dir(0)
	var id: int = IntelKit.spawn(w, &"dart", 0, 0, IntelKit.at(w, home, 100.0, 100.0, 250.0))
	if human:
		var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.HOLD)
		assert_int(w.apply_command(Command.order(1, PackedInt32Array([id]), spec)).code).is_equal(CommandResult.Code.ACCEPTED)
	var cb: CommanderBrain = Ai23Kit.commander(&"cradle", [_book()])
	cb.set_governor(CommandGovernor.new(GovernorParams.from_content(Ai23Kit.content(), Ai23Kit.params())))
	var d: AiDriver = Ai14Kit.driver(w, true, 3)
	d.set_brain(15, cb, true)
	d.schedule_bot(0, tier)
	return [id, cb]


func test_sc27_the_governed_bot_leaves_a_humans_dart_alone_for_sixty_seconds() -> void:
	var w: SimWorld = _world()
	var control_w: SimWorld = _world()
	var control: Array = _setup(control_w, false, 1)
	var _c: Array[SimEvent] = Ai23Kit.run(control_w, 4 * HZ)
	assert_int(control_w.view().order_issuer(control[0])).override_failure_message("control: the governed bot wants this Dart").is_equal(0)
	var got: Array = _setup(w, true, 1)
	var id: int = got[0]
	var _a: Array[SimEvent] = Ai23Kit.run(w, 2)
	var tick0: int = w._orders.head_tick(EntityId.slot(id))
	var open_at: int = tick0 + roundi(Ai23Kit.params().lock_s * float(HZ))
	while w.tick() < open_at - 1:
		w.step()
		var _e: Array[SimEvent] = w.drain_events()
		assert_int(w.view().order_issuer(id)).override_failure_message("the bot ordered the locked Dart at tick %d" % w.tick()).is_equal(1)
	assert_int(w.view().order_head(id).kind).is_equal(OrderSpec.Kind.HOLD)
	var _after: Array[SimEvent] = Ai23Kit.run(w, 5 * HZ)
	assert_int(w.view().order_issuer(id)).override_failure_message("the bot still leaves the Dart alone after the lock").is_equal(0)


func test_sc27_the_governor_holds_back_an_order_the_manager_would_have_sent() -> void:
	var w: SimWorld = _world()
	var got: Array = _setup(w, true, 3)
	var id: int = got[0]
	var cb: CommanderBrain = got[1]
	var _a: Array[SimEvent] = Ai23Kit.run(w, 2)
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.MOVE)
	spec.point = Ai23Kit.sites().slot_dir(0) * 6100.0
	var g: CommandGovernor = cb.governor
	var _n: int = g.grant(0, 3, w.tick())
	var verdict: int = g.admit(0, Command.order(0, PackedInt32Array([id]), spec), w.tick(), w.view())
	assert_int(verdict).is_equal(CommandGovernor.Verdict.LOCKED)
	assert_int(g.st_locked).is_equal(1)
