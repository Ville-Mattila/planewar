extends GdUnitTestSuite
## UX-39: possession through the controller: router mode follows the possessed kind (GROUND only for a ground unit, on the
## ground mapper), AssistContext.valid is true on every possessed-ship tick, secondary_is_bomb is filled from the ship def on
## every possess, the pilot input reaches the sim, the render pose interpolates between two ticks.

const DIRECT_RAW: Dictionary = {"tier": 0, "steer": 0}   # InputClass.TIER_RAW, AssistProfile.Steer.DIRECT

var _mc: MatchController
var _c: ContentSet


func before_test() -> void:
	_c = Ai16Kit.content()
	_mc = auto_free(MatchController.new()) as MatchController
	var s: MatchSetup = MatchSetup.new()
	s.map_id = &"cradle"
	s.seed_value = 5
	var _a: MatchSetup = s.add(MatchSlot.make(0, 0, &"vanguard", PlayerTable.KIND_HUMAN))
	var _b: MatchSetup = s.add(MatchSlot.make(2, 1, &"vanguard", PlayerTable.KIND_BOT, &"easy"))
	var res: Result = _mc.start(s, _c, true)
	assert_bool(res.ok).override_failure_message(res.message).is_true()


## A ship of slot 0 over its Core, flying level at cruise; returns its id (spawned through DEBUG_SPAWN, one tick).
func _spawn_ship(def: StringName, lane: int = 0) -> int:
	var dir: Vector3 = Vector3(0.923879533, 0.382683432, 0.0).normalized()
	var fwd: Vector3 = Vector3(0.0, 0.0, 1.0)
	var sd: ShipDef = _c.ships[int(_c.entity_index[def]) - DefRanges.SHIP_BASE]
	var cmd: Command = CommandPayload.debug_spawn(0, int(_c.entity_index[def]), 0, 0, dir * (Sphere.PLANET_RADIUS + 400.0 + 200.0 * float(lane)), fwd * sd.v_cruise, fwd)
	assert_int(_mc.world().apply_command(cmd).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	for e: SimEvent in _mc.events():
		if e.kind == SimEvent.Kind.SPAWN and _mc.view().team(e.a) == 0 and DefRanges.kind_of(_mc.view().def_id(e.a)) == DefRanges.K_SHIP:
			return e.a
	return 0


func _possess(id: int) -> void:
	assert_int(_mc.possess(id).code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	assert_int(_mc.possessed_id).is_equal(id)


func test_possessing_a_ship_enters_flight_and_fills_the_context_every_tick() -> void:
	var id: int = _spawn_ship(&"dart")
	assert_int(id).is_not_equal(0)
	assert_bool(_mc.assists.ctx.valid).is_false()
	_possess(id)
	assert_int(_mc.router.current_mode()).is_equal(InputRouter.Mode.FLIGHT)
	for i: int in 20:
		assert_bool(_mc.assists.ctx.valid).override_failure_message("tick %d" % i).is_true()
		assert_vector(_mc.assists.ctx.pos).is_equal(_mc.view().pos(id))
		assert_float(_mc.assists.ctx.cruise_speed).is_greater(0.0)
		assert_float(_mc.assists.ctx.agl).is_between(0.0, 1500.0)
		_mc.tick_once()
	var r: CommandResult = _mc.release()
	assert_int(r.code).is_equal(CommandResult.Code.ACCEPTED)
	_mc.tick_once()
	assert_int(_mc.possessed_id).is_equal(0)
	assert_bool(_mc.assists.ctx.valid).is_false()
	assert_int(_mc.router.current_mode()).is_equal(InputRouter.Mode.RTS)


func test_secondary_is_bomb_follows_the_def_on_every_possess() -> void:
	var dart: int = _spawn_ship(&"dart")
	var lancer: int = _spawn_ship(&"lancer", 1)
	assert_int(lancer).is_not_equal(0)
	_possess(dart)
	assert_bool(_mc.assists.ctx.secondary_is_bomb).is_true()
	var _r: CommandResult = _mc.release()
	_mc.tick_once()
	_possess(lancer)
	assert_bool(_mc.assists.ctx.secondary_is_bomb).is_false()
	_r = _mc.release()
	_mc.tick_once()
	assert_bool(_mc.assists.ctx.secondary_is_bomb).is_false()
	_possess(dart)
	assert_bool(_mc.assists.ctx.secondary_is_bomb).is_true()


func test_pilot_input_reaches_the_sim_through_the_router() -> void:
	var id: int = _spawn_ship(&"dart")
	_possess(id)
	_mc.router.sampler = func() -> PilotInput:
		var p: PilotInput = PilotInput.new()
		p.buttons = PilotInput.BRAKE
		return p
	_mc.apply_settings({"tier": InputClass.TIER_RAW})
	var v0: float = _mc.view().vel(id).length()
	for _i: int in 45:
		_mc.tick_once()
	assert_float(_mc.view().vel(id).length()).is_less(v0 - 5.0)


func test_ground_unit_enters_ground_mode_on_the_ground_mapper() -> void:
	var dir: Vector3 = Vector3(0.923879533, 0.382683432, 0.0).normalized()
	_mc.tick_once()   # the spatial hash is built by the first step
	var found: int = 0
	for id: int in _mc.view().ids_near(dir * Sphere.PLANET_RADIUS, 2500.0, Spatial.MASK_GROUND):
		if _mc.view().team(id) == 0:
			found = id
	assert_int(found).is_not_equal(0)
	_possess(found)
	assert_int(_mc.router.current_mode()).is_equal(InputRouter.Mode.GROUND)
	assert_bool(_mc.assists.ctx.valid).is_false()   # not a ship: the stack never runs on the ground
	var seen: Array[PilotInput] = []
	_mc.router.pilot_input.connect(func(p: PilotInput) -> void: seen.append(p))
	_mc.router.ground_mapper.kbm_poller = func() -> KbmState:
		var st: KbmState = KbmState.new()
		st.mouse_delta = Vector2(40.0, 40.0)
		return st
	_mc.tick_once()
	assert_int(seen.size()).is_equal(1)
	assert_float(seen[0].pitch).is_equal(0.0)   # mouse Y never reaches pitch on the ground (A-154)
	assert_float(seen[0].roll).is_equal(0.0)


func test_render_pose_interpolates_the_last_two_ticks() -> void:
	var id: int = _spawn_ship(&"dart")
	assert_bool(_mc.render.has_pose).is_false()
	_possess(id)
	assert_bool(_mc.render.has_pose).is_true()
	assert_vector(_mc.render_pose(1.0).origin).is_equal(_mc.view().pos(id))
	assert_vector(_mc.render_pose(0.0).origin).is_equal(_mc.view().pos(id))   # first pose of a possession holds still
	var prev: Vector3 = _mc.view().pos(id)
	_mc.tick_once()
	var now: Vector3 = _mc.view().pos(id)
	assert_vector(_mc.render_pose(0.0).origin).is_equal(prev)
	assert_vector(_mc.render_pose(1.0).origin).is_equal(now)
	assert_vector(_mc.render_pose(0.5).origin).is_equal(prev.lerp(now, 0.5))


func test_intents_possess_and_release_drive_the_session() -> void:
	var id: int = _spawn_ship(&"dart")
	_mc.router.intent.emit(Intents.POSSESS, {Intents.K_ENTITY: id})
	_mc.tick_once()
	assert_int(_mc.possessed_id).is_equal(id)
	_mc.router.intent.emit(Intents.RELEASE, {})
	_mc.tick_once()
	assert_int(_mc.possessed_id).is_equal(0)


func test_submit_stamps_the_local_slot() -> void:
	var cmd: Command = Command.release(7)
	assert_int(_mc.submit(cmd).code).is_not_equal(CommandResult.Code.ACCEPTED)   # nothing possessed
	assert_int(cmd.player).is_equal(0)


func _held_input() -> PilotInput:
	var p: PilotInput = PilotInput.new()
	p.thrust = 0.7
	p.pitch = 0.2
	return p


## Save while possessing a Dart with a held input; the loaded controller resumes the possession and the run stays identical.
func test_save_load_while_possessing_resumes_possession_and_stays_identical() -> void:
	var id: int = _spawn_ship(&"dart")
	_mc.router.sampler = _held_input
	_mc.apply_settings(DIRECT_RAW)   # AssistState (aim capture, cruise) is client memory, not saved: compare the raw path
	_possess(id)
	for _i: int in 20:
		_mc.tick_once()
	var bytes: PackedByteArray = _mc.save_bytes()
	var ref: Array[PackedByteArray] = []
	for _i: int in 60:
		_mc.tick_once()
		ref.append(_mc.world().serialize())
	var other: MatchController = auto_free(MatchController.new()) as MatchController
	other.router.sampler = _held_input
	other.apply_settings(DIRECT_RAW)
	var res: Result = other.load_bytes(bytes, _c)
	assert_bool(res.ok).override_failure_message(res.message).is_true()
	assert_int(other.possessed_id).is_equal(id)
	assert_int(other.router.current_mode()).is_equal(InputRouter.Mode.FLIGHT)
	assert_bool(other.assists.ctx.valid).is_true()
	assert_bool(other.assists.ctx.secondary_is_bomb).is_true()
	assert_bool(other.render.has_pose).is_true()
	for k: int in 60:
		other.tick_once()
		assert_bool(other.world().serialize() == ref[k]).override_failure_message("diverged at +%d" % k).is_true()
	assert_int(other.tick()).is_equal(_mc.tick())
	assert_bool(other.world().serialize() == ref[59]).override_failure_message("diverged after the load").is_true()

## Assist profile through behaviour: FIRE2 held on a bomb ship is cleared by the Full-tier bomb release (no enemy below) and
## passes at Raw; a settings change and an input class change both keep the profile in force.
func test_assist_profile_changes_the_delivered_input() -> void:
	var id: int = _spawn_ship(&"dart")
	_possess(id)
	_mc.router.sampler = func() -> PilotInput:
		var p: PilotInput = PilotInput.new()
		p.buttons = PilotInput.FIRE2
		return p
	var seen: Array[PilotInput] = []
	_mc.router.pilot_input.connect(func(p: PilotInput) -> void: seen.append(p))
	_mc.apply_settings({"tier": InputClass.TIER_RAW})
	_mc.tick_once()
	assert_int(seen.back().buttons & PilotInput.FIRE2).is_equal(PilotInput.FIRE2)
	_mc.apply_settings({"tier": InputClass.TIER_FULL})
	_mc.tick_once()
	assert_int(seen.back().buttons & PilotInput.FIRE2).is_equal(0)
	var ev: InputEventJoypadButton = InputEventJoypadButton.new()
	ev.pressed = true
	ev.button_index = JOY_BUTTON_A
	_mc.router.route_event(ev, 1000)
	assert_int(_mc.router.input_class()).is_equal(InputClass.Kind.GAMEPAD)
	_mc.tick_once()
	assert_int(seen.back().buttons & PilotInput.FIRE2).is_equal(0)   # still Full after the class change rebuilt the profile
	_mc.apply_settings({"tier": InputClass.TIER_RAW})
	_mc.tick_once()
	assert_int(seen.back().buttons & PilotInput.FIRE2).is_equal(PilotInput.FIRE2)
