extends GdUnitTestSuite
## NET-18 step-4 parity end to end (R0 B.5 step_ship form, AI-10 / GD-55 auto-dock, A-119 docked hold, A-164 / A-165 DOCK
## claim and held-press latch), ServerSession + ClientSession at 150 ms RTT, the rig standing in for NET-19's POSSESS_ACK:
## - a Dart holding DOCK over its pad: the predicted Assist.auto_dock matches the server's (no hard snap, reconciliation
##   error inside the free-flight band), the client holds the parked pose while DOCKED and resumes after LAUNCHED;
## - a loaded Hauler (tow slots full) holding DOCK predicts the same auto-dock as the server (its own wreck never claimed);
## - an empty Hauler pressing DOCK with a free wreck in reach beside a free pad claims it and predicts no assist tick
##   while the press is held;
## - the hook lost to another Hauler on the edge tick costs at most one reconciliation.

const K: GDScript = preload("res://test/unit/sim/salvage/salvage_test_kit.gd")
const OFF: float = 20.0


static func _rtt150() -> FaultModel:
	var m: FaultModel = FaultModel.new()
	m.latency_ms = 75.0
	return m


func _dock_input(buttons: int = PilotInput.DOCK) -> PilotInput:
	var i: PilotInput = PilotInput.new()
	i.buttons = buttons
	return i


## A pad and `def` posed `alt` over it (OFF east), possessed; `wreck_mode` 0 none, 1 free wreck beside, 2 towed wreck.
func _scene(def: StringName, alt: float, wreck_mode: int) -> Dictionary:
	var w: SimWorld = WorldTestKit.world()
	var pad: int = DockingTestKit.pad(w)
	var id: int = DockingTestKit.ship_over(w, def, 0, 0, pad, alt, OFF)
	var s: int = EntityId.slot(id)
	var wreck: int = 0
	if wreck_mode > 0:
		var ws: int = K.wreck_at(w, &"dart", 60.0, w.store().pos[s] + w.store().up[s] * 2.0)
		w.store().fwd[ws] = Sphere.tangent_frame(w.store().pos[ws]).y
		w.store().visible_mask[ws] |= 1
		wreck = w.store().id_of(ws)
		if wreck_mode == 2:
			assert_int(w.economy().salvage.try_attach(s, ws)).is_equal(Salvage.Hook.OK)   # before the client joins: no pair seen
	var r: PredictionRig = PredictionRig.new(w, _rtt150())
	assert_bool(r.join(120)).is_true()
	assert_bool(r.possess(id, 40, DockingTestKit.pose.bind(w, id, pad, alt, OFF, Vector3.ZERO))).is_true()
	return {"w": w, "r": r, "id": id, "pad": pad, "wreck": wreck}


func _docked(w: SimWorld, id: int) -> bool:
	return (w.store().flags[EntityId.slot(id)] & EntityStore.F_DOCKED) != 0


## Holds DOCK until the server docks the ship (or `n` ticks); returns the ticks flown.
func _hold_until_docked(c: Dictionary, n: int) -> int:
	var r: PredictionRig = c["r"]
	for k: int in n:
		if _docked(c["w"], c["id"]):
			return k
		r.fly(_dock_input())
	return n


func test_dart_auto_dock_matches_the_server_holds_docked_and_resumes_after_launch() -> void:
	var c: Dictionary = _scene(&"dart", 80.0, 0)
	var r: PredictionRig = c["r"]
	var p: Prediction = r.cs.prediction
	assert_int(_hold_until_docked(c, 900)).is_less(900)
	assert_int(p.stats.assist_ticks).is_greater(30)
	assert_int(p.stats.hard_snaps).is_equal(0)
	var p95: float = PredictionRig.pct(p.stats.errors, 0.95)
	print("PREDICT dock dart assist=%d corrections=%d reconciles=%d p95=%.3f max=%.3f" % [p.stats.assist_ticks,
			p.stats.corrections, p.stats.reconciles, p95, PredictionRig.pct(p.stats.errors, 1.0)])
	assert_float(p95).is_less(0.35)                                         # the free-flight band (test_prediction)
	for _k: int in 20:
		r.fly(_dock_input(0))
	assert_bool(p.docked).is_true()                                         # A-119: parked pose held
	var held: ShipState = ShipState.new()
	assert_bool(p.state_at(p.newest, held)).is_true()
	assert_float(held.p.distance_to(r.w.store().pos[EntityId.slot(r.unit)])).is_less(0.3)
	var go: PilotInput = PilotInput.new()
	go.thrust = 1.0
	for _k: int in 60:
		r.fly(go)
	assert_bool(_docked(c["w"], c["id"])).is_false()
	assert_bool(p.docked).is_false()                                        # flags bit 2 clear and LAUNCHED arrived
	for _k: int in 30:
		r.fly(go)
	assert_int(p.stats.hard_snaps).is_equal(0)
	assert_float(PredictionRig.pct(p.stats.errors, 0.95)).is_less(0.35)


func test_loaded_hauler_holding_dock_auto_docks_like_the_server() -> void:
	var c: Dictionary = _scene(&"hauler", 80.0, 2)
	var r: PredictionRig = c["r"]
	var p: Prediction = r.cs.prediction
	var acted: bool = false
	for _k: int in 900:
		if _docked(c["w"], c["id"]):
			break
		r.fly(_dock_input())
		acted = acted or r.w._assist_dock.phase[0] >= LandingController.Phase.TRANSITION
	assert_bool(acted).is_true()
	assert_int(p.stats.claims).is_equal(0)                                  # the own towed wreck is never claimed
	assert_int(p.stats.assist_ticks).is_greater(30)
	assert_int(p.stats.hard_snaps).is_equal(0)
	print("PREDICT dock loaded hauler assist=%d corrections=%d p95=%.3f" % [p.stats.assist_ticks, p.stats.corrections,
			PredictionRig.pct(p.stats.errors, 0.95)])
	assert_float(PredictionRig.pct(p.stats.errors, 0.95)).is_less(0.35)


func test_empty_hauler_hooks_the_free_wreck_and_predicts_no_assist_while_held() -> void:
	var c: Dictionary = _scene(&"hauler", 60.0, 1)
	var r: PredictionRig = c["r"]
	var p: Prediction = r.cs.prediction
	for _k: int in 40:
		r.fly(_dock_input())
		assert_int(r.w._assist_dock.phase[0]).is_less(LandingController.Phase.TRANSITION)
	var ws: int = EntityId.slot(c["wreck"])
	assert_int(r.w.store().link[ws]).is_equal(c["id"])                     # the server hooked it on the edge tick
	assert_int(p.stats.claims).is_equal(1)
	assert_int(p.stats.unclaimed).is_equal(0)
	assert_int(p.stats.assist_ticks).is_equal(0)
	assert_int(p.stats.hard_snaps).is_equal(0)
	assert_int(p.stats.corrections).is_less_equal(1)


func test_the_hook_lost_to_another_hauler_costs_at_most_one_reconciliation() -> void:
	var c: Dictionary = _scene(&"hauler", 60.0, 1)
	var r: PredictionRig = c["r"]
	var w: SimWorld = c["w"]
	var p: Prediction = r.cs.prediction
	var ws: int = EntityId.slot(c["wreck"])
	var other: int = EntityId.slot(DockingTestKit.ship_over(w, &"hauler", 2, 0, c["pad"], 300.0, -200.0))
	var lost: bool = false
	var before: int = -1
	for _k: int in 60:
		r.fly(_dock_input())
		if p.first_input_tick > 0 and not lost and w.tick() == p.first_input_tick - 1:
			assert_int(p.stats.claims).is_equal(1)                          # predicted from a view where the wreck is free
			w.store().pos[other] = w.store().pos[ws] + Sphere.tangent_frame(w.store().pos[ws]).x * 25.0   # in reach, clear of A
			w.store().vel[other] = w.store().vel[EntityId.slot(c["id"])]
			assert_int(w.economy().salvage.try_attach(other, ws)).is_equal(Salvage.Hook.OK)
			lost = true
			before = p.stats.corrections
	assert_bool(lost).is_true()
	assert_int(w.store().link[ws]).is_equal(w.store().id_of(other))
	assert_int(p.stats.unclaimed).is_equal(1)
	assert_int(p.stats.hard_snaps).is_equal(0)
	assert_int(p.stats.corrections - before).is_less_equal(1)
	assert_int(p.stats.assist_ticks).is_greater(0)                          # the predicted assist resumes with the server's
