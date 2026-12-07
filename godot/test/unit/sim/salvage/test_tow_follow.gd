extends GdUnitTestSuite
## GD-37 W14 (sim/salvage/MODULE.md; R0 C3-17, B.20 A-104; 03 s5.7): the kinematic tether. A towed wreck follows the anchor
## 25 m behind / 8 m below the Hauler through a critically damped spring (tau 0.4 s), a second wreck sits one more
## `tether_len_m` back (rank in ascending wreck slot), nothing collides with it, a towing ship turns at `tow_turn_rate_mult`,
## and a landing drops the tows before `link = pad`. The follow is driven directly (`Salvage.follow.step`) where the hauler's
## path is scripted, and through `SimWorld.step` where the real kinematics matter.

const K: GDScript = preload("res://test/unit/sim/salvage/salvage_test_kit.gd")
const DT: float = 1.0 / 30.0


func _common() -> FlightCommonDef:
	return WorldTestKit.content().flight_common


func _anchor(w: SimWorld, h: int, rank: int = 0) -> Vector3:
	var st: EntityStore = w.store()
	var c: FlightCommonDef = _common()
	return st.pos[h] - st.fwd[h] * (c.tether_len_m * float(rank + 1)) - st.up[h] * c.tether_drop_m


# A hauler hooked to `n` wrecks in one place; returns [hauler, wreck, wreck...].
func _tow(w: SimWorld, owner: int, n: int) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	var h: int = K.put(w, &"hauler", owner, 0, 20.0, 3000.0)
	var _a: bool = out.push_back(h)
	var st: EntityStore = w.store()
	st.fwd[h] = Vector3(0.0, 1.0, 0.0)
	st.up[h] = st.pos[h].normalized()
	for i: int in n:
		var wr: int = K.wreck_at(w, &"dart", 60.0, K.at(0.0, 3000.0 + float(i)))
		assert_int(w.economy().salvage.try_attach(h, wr)).is_equal(Salvage.Hook.OK)
		var _b: bool = out.push_back(wr)
	return out


func _follow(w: SimWorld, ticks: int) -> void:
	for _i: int in ticks:
		w.economy().salvage.follow.step(DT)


func test_the_tether_numbers_are_the_flight_common_fields() -> void:
	var c: FlightCommonDef = _common()
	assert_float(c.tether_len_m).is_equal(25.0)
	assert_float(c.tether_drop_m).is_equal(8.0)
	assert_float(c.tether_tau_s).is_equal(0.4)
	assert_float(c.tow_turn_rate_mult).is_equal(0.6)


func test_a_towed_wreck_settles_on_the_anchor_and_takes_the_haulers_orientation() -> void:
	var w: SimWorld = K.world()
	var t: PackedInt32Array = _tow(w, 0, 1)
	_follow(w, 150)
	var st: EntityStore = w.store()
	assert_vector(st.pos[t[1]]).is_equal_approx(_anchor(w, t[0]), Vector3.ONE * 0.01)
	assert_vector(st.fwd[t[1]]).is_equal_approx(st.fwd[t[0]], Vector3.ONE * 1e-5)
	assert_vector(st.up[t[1]]).is_equal_approx(st.up[t[0]], Vector3.ONE * 1e-5)
	assert_float(st.vel[t[1]].length()).is_less(0.01)
	assert_int(st.dirty[t[1]] & EntityStore.DIRTY_POSE).is_equal(EntityStore.DIRTY_POSE)


func test_the_spring_is_critically_damped_with_the_def_time_constant() -> void:
	var w: SimWorld = K.world()
	var t: PackedInt32Array = _tow(w, 0, 1)
	var st: EntityStore = w.store()
	st.pos[t[1]] = _anchor(w, t[0]) + Vector3(0.0, 0.0, 10.0)           # 10 m off, at rest
	var tau: float = _common().tether_tau_s
	var steps: int = roundi(tau / DT)                                     # about one time constant
	_follow(w, steps)
	var off: float = st.pos[t[1]].distance_to(_anchor(w, t[0]))
	var tt: float = float(steps) * DT
	var want: float = 10.0 * (1.0 + tt / tau) * exp(-tt / tau)            # (1 + t/tau) e^(-t/tau) x0
	assert_float(off).is_equal_approx(want, 0.05)
	var prev: float = off
	for _i: int in 90:                                                    # never overshoots: the offset only shrinks
		_follow(w, 1)
		var d: float = st.pos[t[1]].distance_to(_anchor(w, t[0]))
		assert_float(d).is_less_equal(prev + 1e-4)
		prev = d


func test_a_second_wreck_takes_its_offset_from_its_rank_in_wreck_slot_order() -> void:
	var w: SimWorld = K.world()
	var h: int = K.put(w, &"hauler", K.FOUNDRY_SLOT, 0, 20.0, 3000.0)
	var st: EntityStore = w.store()
	st.fwd[h] = Vector3(0.0, 1.0, 0.0)
	st.up[h] = st.pos[h].normalized()
	var lo: int = K.wreck_at(w, &"dart", 60.0, K.at(0.0, 3000.0))
	var hi: int = K.wreck_at(w, &"dart", 60.0, K.at(0.0, 3002.0))
	assert_int(lo).is_less(hi)
	assert_int(w.economy().salvage.try_attach(h, hi)).is_equal(Salvage.Hook.OK)   # hooked first, but the higher slot
	assert_int(w.economy().salvage.try_attach(h, lo)).is_equal(Salvage.Hook.OK)
	_follow(w, 200)
	assert_vector(st.pos[lo]).is_equal_approx(_anchor(w, h, 0), Vector3.ONE * 0.01)
	assert_vector(st.pos[hi]).is_equal_approx(_anchor(w, h, 1), Vector3.ONE * 0.01)
	assert_int(w.economy().salvage.drop(h)).is_equal(2)


func test_a_wreck_at_rest_or_tethered_to_nobody_is_left_alone() -> void:
	var w: SimWorld = K.world()
	var wr: int = K.wreck_at(w, &"dart", 60.0, K.at(0.0, 3000.0))
	var st: EntityStore = w.store()
	var before: Vector3 = st.pos[wr]
	_follow(w, 5)
	assert_vector(st.pos[wr]).is_equal(before)
	st.flags[wr] |= EntityStore.F_TETHERED
	st.link[wr] = 0
	_follow(w, 5)
	assert_vector(st.pos[wr]).is_equal(before)


# 1 g (rules.gravity) level turn at loaded cruise, the hauler's pose scripted: pos advances, fwd yaws about the fixed up.
func test_the_wreck_stays_within_10_m_of_the_attach_point_in_a_1_g_turn() -> void:
	var w: SimWorld = K.world()
	var t: PackedInt32Array = _tow(w, 0, 1)
	var st: EntityStore = w.store()
	var g: float = WorldTestKit.content().rules.gravity
	var v: float = 35.0                                                   # hauler v_cruise_loaded
	var rate: float = g / v                                               # a = v * omega = 1 g
	var worst: float = 0.0
	for i: int in 900:                                                    # 30 s of a 204 m circle
		var f: Vector3 = st.fwd[t[0]]
		var u: Vector3 = st.up[t[0]]
		st.fwd[t[0]] = Quaternion(u, rate * DT) * f
		st.pos[t[0]] += st.fwd[t[0]] * (v * DT)
		st.vel[t[0]] = st.fwd[t[0]] * v
		st.rates[t[0]] = Vector3(0.0, rate, 0.0)
		_follow(w, 1)
		if i >= 90:
			worst = maxf(worst, st.pos[t[1]].distance_to(_anchor(w, t[0])))
	assert_float(worst).is_less(10.0)
	assert_float(worst).is_less(3.0)                                      # the velocity feed-forward leaves only the 1 g residual


func test_the_hook_pull_in_from_33_m_converges_inside_10_m_within_a_second() -> void:
	var w: SimWorld = K.world()
	var t: PackedInt32Array = _tow(w, 0, 1)
	var st: EntityStore = w.store()
	st.pos[t[1]] = _anchor(w, t[0]) + Vector3(0.0, 0.0, 33.0)
	_follow(w, 30)
	assert_float(st.pos[t[1]].distance_to(_anchor(w, t[0]))).is_less(10.0)


func test_a_towed_wreck_collides_with_nothing_not_even_the_terrain() -> void:
	var w: SimWorld = K.world()
	var t: PackedInt32Array = _tow(w, 0, 1)
	var st: EntityStore = w.store()
	for _i: int in 150:
		st.pos[t[0]] = K.at(3.0, 3000.0)                                  # 3 m up: the wreck settles 5 m underground
		st.vel[t[0]] = Vector3.ZERO
		w.step()
	assert_float(st.pos[t[1]].length() - Sphere.PLANET_RADIUS).is_less(0.0)
	assert_bool((st.flags[t[1]] & EntityStore.F_ALIVE) != 0).is_true()
	assert_bool(K.tethered(w, t[1])).is_true()
	assert_int(K.of_kind(w.drain_events(), SimEvent.Kind.DEATH).size()).is_equal(0)


func test_a_released_wreck_comes_to_rest_on_the_surface_with_no_velocity() -> void:
	var w: SimWorld = K.world()
	var t: PackedInt32Array = _tow(w, 0, 1)
	var st: EntityStore = w.store()
	st.pos[t[0]] = K.at(120.0, 3000.0)
	st.vel[t[0]] = Vector3(0.0, 30.0, 0.0)
	_follow(w, 60)
	assert_float(st.vel[t[1]].length()).is_greater(1.0)
	assert_int(w.economy().salvage.drop(t[0])).is_equal(1)
	assert_float(st.pos[t[1]].length() - Sphere.PLANET_RADIUS).is_equal_approx(0.0, 0.01)   # flat datum
	assert_vector(st.vel[t[1]]).is_equal(Vector3.ZERO)
	assert_int(st.link[t[1]]).is_equal(0)


func test_a_towing_ship_turns_at_tow_turn_rate_mult_of_its_rate() -> void:
	var w: SimWorld = K.world()
	var free: int = K.put(w, &"hauler", 0, 0, 20.0, 3000.0)
	var tow: int = K.put(w, &"hauler", 0, 0, 20.0, 3500.0)
	var wr: int = K.wreck_at(w, &"dart", 60.0, K.at(0.0, 3500.0))
	assert_int(w.economy().salvage.try_attach(tow, wr)).is_equal(Salvage.Hook.OK)
	var ins: InputSlots = w._inputs
	for s: int in [free, tow]:
		ins.e_yaw[s] = 1.0
		ins.e_pitch[s] = 1.0
		ins.e_roll[s] = 1.0
	for _i: int in 10:
		w.step()
	var def: ShipDef = WorldTestKit.content().ships[WorldTestKit.def_id(&"hauler") - DefRanges.SHIP_BASE]
	var m: float = _common().tow_turn_rate_mult
	var st: EntityStore = w.store()
	assert_float(st.rates[free].y).is_equal_approx(deg_to_rad(def.yaw_rate_dps), 1e-4)
	assert_float(st.rates[tow].y).is_equal_approx(deg_to_rad(def.yaw_rate_dps) * m, 1e-4)
	assert_float(st.rates[tow].x).is_equal_approx(deg_to_rad(def.pitch_rate_dps) * m, 1e-4)
	assert_float(st.rates[tow].z).is_equal_approx(deg_to_rad(def.roll_rate_dps) * m, 1e-4)
	assert_int(w.economy().salvage.drop(tow)).is_equal(1)                 # released: full rate again
	for _i: int in 10:
		w.step()
	assert_float(st.rates[tow].y).is_equal_approx(deg_to_rad(def.yaw_rate_dps), 1e-4)


func test_a_landing_hauler_drops_its_tows_before_link_is_written() -> void:
	var w: SimWorld = WorldTestKit.world()
	var pad: int = DockingTestKit.pad(w)
	var id: int = DockingTestKit.ship_over(w, &"hauler", 0, 0, pad, 6.0)
	var h: int = EntityId.slot(id)
	var st: EntityStore = w.store()
	var wr: int = K.wreck_at(w, &"dart", 60.0, st.pos[h] - st.fwd[h] * 20.0)
	assert_int(w.economy().salvage.try_attach(h, wr)).is_equal(Salvage.Hook.OK)
	var _d: Array[SimEvent] = w.drain_events()
	var band: int = DockingTestKit.contact(w, id, pad, 1.0, 1.0, 0.0, 0.0)
	assert_int(band).is_not_equal(Collision.L_DESTROY)
	assert_int(st.link[h]).is_equal(pad)                                  # the ship end is the pad now ...
	assert_int(st.link[wr]).is_equal(0)                                   # ... and the wreck end is free, not the pad
	assert_bool(K.tethered(w, wr)).is_false()
	assert_bool(K.tethered(w, h)).is_false()
	var kinds: PackedInt32Array = WorldTestKit.kinds(w.drain_events())
	assert_int(kinds.find(SimEvent.Kind.UNTETHERED)).is_greater_equal(0)
	assert_int(kinds.find(SimEvent.Kind.UNTETHERED)).is_less(kinds.find(SimEvent.Kind.DOCKED))
	assert_int(w.economy().salvage.towed_count(h)).is_equal(0)
