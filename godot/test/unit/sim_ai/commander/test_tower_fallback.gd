extends GdUnitTestSuite
## AI-26 review fix (05 s7.5 Defence, spending order defence first): when the tower the TowerPlacer asks for is not
## affordable, the Defence rule builds the most expensive tower that is, instead of waiting for funds while the roster's
## spending keeps the pool under it. `TowerFallback.pick(def, low, high, missile, host)`; `CommanderHost.ore_cost(def)`.


func _host(ore_left: int) -> CommanderHost:
	var w: SimWorld = Ai23Kit.world(26, &"cradle", false)
	var st: Vector3 = w.view().stockpile(0)
	if int(st.x) > ore_left:
		assert_bool(w.economy().economy.try_spend(0, int(st.x) - ore_left, 0)).is_true()
	else:
		w.economy().economy.credit(0, ore_left - int(st.x), 0)
	var h: CommanderHost = Ai23Kit.commander().host
	h.bind_think(w.view(), null, null, 0, 0, 3, PackedInt32Array())
	return h


func _pick(h: CommanderHost, want: StringName) -> int:
	return TowerFallback.pick(Ai23Kit.def(want), Ai23Kit.def(&"autocannon_turret"), Ai23Kit.def(&"flak_battery"), Ai23Kit.def(&"missile_tower"), h)


func test_the_costs_order_the_towers() -> void:
	var h: CommanderHost = _host(1000)
	assert_int(h.ore_cost(Ai23Kit.def(&"autocannon_turret"))).is_equal(200)
	assert_int(h.ore_cost(Ai23Kit.def(&"flak_battery"))).is_greater(h.ore_cost(Ai23Kit.def(&"autocannon_turret")))


func test_an_affordable_tower_is_kept() -> void:
	var h: CommanderHost = _host(1000)
	assert_int(_pick(h, &"flak_battery")).is_equal(Ai23Kit.def(&"flak_battery"))


func test_an_unaffordable_tower_falls_back_to_the_most_expensive_affordable_one() -> void:
	var h: CommanderHost = _host(250)
	assert_int(_pick(h, &"flak_battery")).is_equal(Ai23Kit.def(&"autocannon_turret"))
	assert_int(_pick(h, &"missile_tower")).is_equal(Ai23Kit.def(&"autocannon_turret"))


func test_nothing_affordable_keeps_the_asked_tower_so_the_rule_waits_for_funds() -> void:
	var h: CommanderHost = _host(50)
	assert_int(_pick(h, &"flak_battery")).is_equal(Ai23Kit.def(&"flak_battery"))
