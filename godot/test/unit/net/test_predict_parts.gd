extends GdUnitTestSuite
## NET-18 prediction parts without a server: PredictCorrect's quantisation-consistency rule (a consistent prediction is
## kept bit for bit; position / velocity clamp into the band; orientation turns only past ORI_TOL_RAD), PredictPilot's
## A-178 towing stamps, PredictLatch's A-164 / A-165 spent rule, PredictSmooth's blend / clamp / decay, PredictRing's
## input slots, and PredictStep's mirrored LandingController ordinals.

const DT: float = 1.0 / 30.0


func _frame(p: Vector3, v: Vector3, fwd: Vector3, up: Vector3, t: int) -> BaselineFrame:
	var f: BaselineFrame = BaselineFrame.new()
	var q: int = Codec.quantize_pos(p)
	f.set_full(3, t, q, Codec.quantize_quat(PredictCorrect.wire_quat(fwd, up)), Codec.quantize_vel(v, Codec.pos_cell(q)), 100, 0, -1)
	return f


func _state(p: Vector3, v: Vector3, fwd: Vector3, up: Vector3) -> ShipState:
	var s: ShipState = ShipState.new()
	s.p = p
	s.v = v
	s.fwd = fwd
	s.up = up
	return s


func test_a_consistent_prediction_is_kept_bit_for_bit() -> void:
	var p: Vector3 = Vector3(Sphere.PLANET_RADIUS + 500.0, 12.0, -7.0)
	var v: Vector3 = Vector3(0.0, 110.0, 4.0)
	var fwd: Vector3 = Vector3(0.0, 1.0, 0.0)
	var up: Vector3 = Vector3(1.0, 0.0, 0.0)
	var f: BaselineFrame = _frame(p, v, fwd, up, 100)
	var s: ShipState = _state(p + Vector3(0.0, 0.05, 0.0), v + Vector3(0.0, 0.4, 0.0), fwd, up)
	var before: Vector3 = s.p
	assert_int(PredictCorrect.correct(s, f, 3, 100, false, 6.0, DT)).is_equal(0)
	assert_that(s.p).is_equal(before)
	assert_float(PredictCorrect.server_pos(f, 3, 100, false, 6.0, DT).distance_to(p)).is_less(0.05)


# The point `k` levels east of the held entry (the other axes on their held level).
func _east_of_held(f: BaselineFrame, k: float) -> Vector3:
	var cell: int = Codec.pos_cell(f.pos[3])
	var b: Basis = Codec.cell_frame(cell)
	var lv: Vector3i = f.shown_levels(3, 100, false, 6.0, DT)
	return Codec.cell_centre(cell) + b.x * ((float(lv.x) + k) * Codec.POS_EN_QUANTUM - Codec.POS_EN_HALF) \
			+ b.y * (float(lv.y) * Codec.POS_EN_QUANTUM - Codec.POS_EN_HALF) + b.z * (float(lv.z) * Codec.POS_U_QUANTUM + Codec.POS_U_MIN)


func test_a_prediction_on_the_rounding_edge_is_kept_and_one_past_the_slack_is_clamped_inside() -> void:
	var p: Vector3 = Vector3(Sphere.PLANET_RADIUS + 500.0, 12.0, -7.0)
	var fwd: Vector3 = Vector3(0.0, 1.0, 0.0)
	var up: Vector3 = Vector3(1.0, 0.0, 0.0)
	var f: BaselineFrame = _frame(p, Vector3.ZERO, fwd, up, 100)
	var s: ShipState = _state(_east_of_held(f, 3.55), Vector3.ZERO, fwd, up)   # rounds to 4 levels, truth may be 3.49
	var before: Vector3 = s.p
	assert_int(PredictCorrect.correct(s, f, 3, 100, false, 6.0, DT) & PredictCorrect.FIXED_POS).is_equal(0)
	assert_that(s.p).is_equal(before)
	s.p = _east_of_held(f, 3.7)
	assert_int(PredictCorrect.correct(s, f, 3, 100, false, 6.0, DT) & PredictCorrect.FIXED_POS).is_equal(PredictCorrect.FIXED_POS)
	assert_float(s.p.distance_to(_east_of_held(f, float(PredictCorrect.POS_BAND)))).is_less(0.001)


func test_inconsistent_parts_move_into_the_band_only() -> void:
	var p: Vector3 = Vector3(Sphere.PLANET_RADIUS + 500.0, 12.0, -7.0)
	var v: Vector3 = Vector3(0.0, 110.0, 4.0)
	var fwd: Vector3 = Vector3(0.0, 1.0, 0.0)
	var up: Vector3 = Vector3(1.0, 0.0, 0.0)
	var f: BaselineFrame = _frame(p, v, fwd, up, 100)
	var s: ShipState = _state(p + Vector3(0.0, 1.0, 0.0), v + Vector3(0.0, 5.0, 0.0), fwd, up)
	var fixed: int = PredictCorrect.correct(s, f, 3, 100, false, 6.0, DT)
	assert_int(fixed & (PredictCorrect.FIXED_POS | PredictCorrect.FIXED_VEL)).is_equal(PredictCorrect.FIXED_POS | PredictCorrect.FIXED_VEL)
	assert_int(fixed & PredictCorrect.FIXED_ORI).is_equal(0)
	var d: float = s.p.distance_to(PredictCorrect.server_pos(f, 3, 100, false, 6.0, DT))
	assert_float(d).is_less(0.25)                               # inside 3 levels per axis
	assert_float(d).is_greater(0.05)                            # moved to the band edge, not to the centre
	assert_int(PredictCorrect.correct(s, f, 3, 100, false, 6.0, DT)).is_equal(0)   # now consistent: idempotent


func test_orientation_turns_only_past_the_tolerance() -> void:
	var p: Vector3 = Vector3(Sphere.PLANET_RADIUS + 500.0, 0.0, 0.0)
	var fwd: Vector3 = Vector3(0.0, 1.0, 0.0)
	var up: Vector3 = Vector3(1.0, 0.0, 0.0)
	var f: BaselineFrame = _frame(p, Vector3.ZERO, fwd, up, 10)
	var small: ShipState = _state(p, Vector3.ZERO, fwd.rotated(up, 0.0005), up)
	assert_int(PredictCorrect.correct(small, f, 3, 10, false, 6.0, DT)).is_equal(0)
	var big: ShipState = _state(p, Vector3.ZERO, fwd.rotated(up, 0.02), up)
	assert_int(PredictCorrect.correct(big, f, 3, 10, false, 6.0, DT)).is_equal(PredictCorrect.FIXED_ORI)
	var ang: float = PredictCorrect.wire_quat(big.fwd, big.up).angle_to(Codec.dequantize_quat(f.ori[3]))
	assert_float(ang).is_equal_approx(PredictCorrect.ORI_TOL_RAD, 1e-4)


func test_towing_stamp_applies_after_its_tick_and_never_before_the_ack() -> void:
	var pp: PredictPilot = PredictPilot.new()
	var blk: PilotBlock = PilotBlock.new()
	pp.reset(100, false)
	assert_bool(pp.towing_at(101)).is_false()                   # 1.0 between POSSESS_ACK and the first block
	blk.towing = true
	pp.intake(99, blk)                                           # older than the possession: ignored
	assert_bool(pp.towing_at(101)).is_false()
	pp.intake(105, blk)
	assert_bool(pp.towing_at(105)).is_false()                   # block T applies to ticks > T
	assert_bool(pp.towing_at(106)).is_true()
	blk.towing = false
	blk.fuel_ds = 0
	pp.intake(110, blk)
	assert_bool(pp.towing_at(108)).is_true()
	assert_bool(pp.towing_at(111)).is_false()
	assert_bool(pp.fuel_empty).is_true()
	pp.intake(110, blk)                                          # not newer: no change
	assert_int(pp.seen).is_equal(110)


func test_latch_is_spent_while_the_press_is_held() -> void:
	var ring: PredictRing = PredictRing.new()
	var i: PilotInput = PilotInput.new()
	for t: int in range(10, 20):
		i.buttons = PilotInput.DOCK if t >= 12 and t < 16 else 0
		ring.set_input(t, i, true)
	assert_bool(PredictLatch.edge(ring, 12)).is_true()
	assert_bool(PredictLatch.edge(ring, 13)).is_false()
	var l: PredictLatch = PredictLatch.new()
	l.set_at(12, ring, 19)
	assert_int(l.end).is_equal(16)
	assert_bool(l.spent(12)).is_false()                          # the edge tick itself is the claim's
	assert_bool(l.spent(15)).is_true()
	assert_bool(l.spent(16)).is_false()
	var m: PredictLatch = PredictLatch.new()
	m.set_at(12, ring, 13)
	assert_int(m.end).is_equal(-1)
	m.note_input(16, 0)
	assert_int(m.end).is_equal(16)


func test_smoothing_blends_clamps_and_decays() -> void:
	var ring: PredictRing = PredictRing.new()
	var s: ShipState = _state(Vector3(0.0, 0.0, 0.0), Vector3.ZERO, Vector3(0.0, 0.0, -1.0), Vector3.UP)
	ring.save_ship(40, s)
	s.p = Vector3(2.0, 0.0, 0.0)
	ring.save_ship(41, s)
	var sm: PredictSmooth = PredictSmooth.new()
	assert_float(sm.render(ring, 41, 0.5).p.x).is_equal_approx(1.0, 1e-6)
	sm.absorb(Vector3(10.0, 0.0, 0.0))
	assert_float(sm.offset.length()).is_equal_approx(PredictSmooth.SMOOTH_CLAMP_M, 1e-5)
	sm.reset()
	sm.absorb(Vector3(-1.0, 0.0, 0.0))
	ring.save_ship(43, s)
	ring.save_ship(44, s)
	var _a: ShipState = sm.render(ring, 41, 0.0)
	var _b: ShipState = sm.render(ring, 44, 0.0)                  # 3 ticks = 100 ms later
	assert_float(sm.offset.length()).is_less(0.06)               # 95 % gone after SMOOTH_MS


func test_ring_inputs_and_mirrored_ordinals() -> void:
	var ring: PredictRing = PredictRing.new()
	var i: PilotInput = PilotInput.new()
	i.pitch = 0.5
	i.buttons = PilotInput.BOOST
	ring.set_input(70, i, true)
	var o: PilotInput = PilotInput.new()
	ring.input_of(70, o)
	assert_int(o.buttons).is_equal(PilotInput.BOOST)
	assert_float(o.pitch).is_equal_approx(0.5, 0.01)
	ring.input_of(70 + PredictRing.SIZE, o)                      # same slot, other tick: neutral
	assert_int(o.buttons).is_equal(0)
	assert_bool(ring.sent(70)).is_true()
	ring.set_input(71, i, false)
	assert_bool(ring.sent(71)).is_false()
	assert_int(PredictStep.PHASE_TRANSITION).is_equal(LandingController.Phase.TRANSITION)
	assert_int(PredictStep.ABORT_PAD_INVALID).is_equal(LandingController.Abort.PAD_INVALID)


func test_stream_masks_the_reuse_zeroes_an_empty_tank_and_flags_the_release_edge() -> void:
	var stream: PredictStream = PredictStream.new()
	var sender: InputSender = InputSender.new()
	var i: PilotInput = PilotInput.new()
	i.thrust = 1.0
	i.buttons = PilotInput.BRAKE | PilotInput.FIRE1 | PilotInput.RELEASE
	var q: PilotInput = stream.push(sender, 10, i, false)
	assert_int(q.buttons).is_equal(i.buttons)
	assert_bool(stream.release_edge).is_true()
	assert_int(stream.push(sender, 11, null, false).buttons).is_equal(PilotInput.BRAKE)   # A-44
	assert_bool(stream.release_edge).is_false()
	assert_float(stream.push(sender, 12, i, true).thrust).is_equal(0.0)
	stream.reset()
	assert_int(stream.push(sender, 13, null, false).buttons).is_equal(0)                  # nothing to reuse
