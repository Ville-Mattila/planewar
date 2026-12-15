extends GdUnitTestSuite
## AI-15 (R0 A-186.2): `SimView.wreck_life_s(id)` over real wrecks: the seconds a live wreck has left before W4 frees it
## (`spawn_tick + wreck_lifetime_s x tick_hz - tick`), falling with the ticks, 0.0 for a non-wreck, a zero id or a gone wreck,
## -1.0 on a view without data.

const K: GDScript = preload("res://test/unit/sim/salvage/salvage_test_kit.gd")


func _life_s() -> float:
	return WorldTestKit.content().economy.wreck_lifetime_s


func test_a_fresh_wreck_has_the_whole_lifetime_and_it_falls_with_the_ticks() -> void:
	var w: SimWorld = K.world()
	var v: SimView = w.view()
	var wr: int = w.store().id_of(K.wreck_at(w, &"dart", 60.0, K.at(0.0, 3000.0)))
	var hz: float = float(WorldTestKit.rules().tick_hz)
	assert_float(v.wreck_life_s(wr)).is_equal_approx(_life_s(), 1.0 / hz)
	var _ev: Array[SimEvent] = K.steps(w, int(hz) * 10)
	assert_float(v.wreck_life_s(wr)).is_equal_approx(_life_s() - 10.0, 1.0 / hz)


func test_a_wreck_one_tick_from_expiry_reports_one_tick_and_a_gone_wreck_zero() -> void:
	var w: SimWorld = K.world()
	var v: SimView = w.view()
	var wr: int = w.store().id_of(K.wreck_at(w, &"dart", 60.0, K.at(0.0, 3200.0)))
	var hz: float = float(WorldTestKit.rules().tick_hz)
	w.store().spawn_tick[EntityId.slot(wr)] = w.tick() + 2 - roundi(_life_s() * hz)
	assert_float(v.wreck_life_s(wr)).is_equal_approx(2.0 / hz, 1.0e-4)
	var _ev: Array[SimEvent] = K.steps(w, 3)
	assert_bool(w.store().alive(wr)).is_false()
	assert_float(v.wreck_life_s(wr)).is_equal(0.0)


func test_a_ship_and_a_zero_id_report_zero_and_a_view_without_data_minus_one() -> void:
	var w: SimWorld = K.world()
	var ship: int = w.store().id_of(K.put(w, &"hauler", 0, 0, 20.0, 3000.0))
	assert_float(w.view().wreck_life_s(ship)).is_equal(0.0)
	assert_float(w.view().wreck_life_s(0)).is_equal(0.0)
	assert_float(SimView.new().wreck_life_s(123)).is_equal(-1.0)
