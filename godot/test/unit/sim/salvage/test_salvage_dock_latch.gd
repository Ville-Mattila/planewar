extends GdUnitTestSuite
## GD-55 / R0 B.34 A-164 (sim/salvage MODULE.md W12): Salvage owns the held-DOCK latch. Per player slot the EntityId of the ship
## whose press hooked (`dock_spent(p)` = non-zero), set in step 10 when `_dock_pass` links the claimed wreck, cleared in
## `claim_docks` (all 8 slots, before the empty-wreck early return) when the player no longer possesses that ship or that ship
## does not hold DOCK. Saved in S4 (FORMAT + 1 together with the AutoDock state); the claim itself stays unsaved.
## Tests (e)-(i) of the acceptance, plus the state contract.

const K: GDScript = preload("res://test/unit/sim/salvage/salvage_test_kit.gd")
const DOCK: int = PilotInput.DOCK
const HELD_TICKS: int = 90

var _orig: Dictionary = {}


func before_test() -> void:
	_orig = AutoDockKit.patch_hauler()


func after_test() -> void:
	AutoDockKit.unpatch_hauler(_orig)


func _sal(c: Dictionary) -> Salvage:
	var w: SimWorld = c["w"]
	return w._econ.salvage


func test_the_latch_is_set_by_the_hook_in_step_10_and_names_the_ship() -> void:
	var c: Dictionary = AutoDockKit.setup(&"hauler", true)
	assert_bool(_sal(c).dock_spent(0)).is_false()
	AutoDockKit.hold(c, DOCK)
	assert_bool(_sal(c).dock_spent(0)).is_true()
	assert_int(_sal(c).dock_latch[0]).is_equal(c["id"])
	assert_bool(_sal(c).dock_claimed(0)).is_false()             # the claim is spent inside the tick
	assert_bool(_sal(c).dock_spent(1)).is_false()


# (e) setup (a) with DOCK held for 90 more ticks: no assist tick; release, then a press with no free wreck in reach: acts.
func test_e_a_held_press_stays_latched_and_a_fresh_press_acts() -> void:
	var c: Dictionary = AutoDockKit.setup(&"hauler", true)
	var w: SimWorld = c["w"]
	AutoDockKit.hold(c, DOCK)
	w._econ.docking.pilots.h_pos[0] = Vector3.ZERO
	for _i: int in HELD_TICKS:
		AutoDockKit.hold(c, DOCK)
		assert_bool(AutoDockKit.acting(w)).is_false()
		assert_bool(_sal(c).dock_spent(0)).is_true()
	assert_vector(w._econ.docking.pilots.h_pos[0]).is_equal(Vector3.ZERO)   # no assist tick in the whole hold
	AutoDockKit.hold(c, 0)
	assert_bool(_sal(c).dock_spent(0)).is_false()
	AutoDockKit.hold(c, DOCK)                                   # the only wreck is tethered: no claim, DOCK keeps its auto-dock meaning
	assert_bool(AutoDockKit.acting(w)).is_true()


# (f) a claim whose hook fails in step 10 sets no latch: auto_dock acts from the next tick. The wreck expires in that step
# (`_dock_pass` runs before the W6 auto-hook, so another Hauler cannot take it first; the failure paths are the same: the
# claimed wreck is gone or already tethered when the pass links).
func test_f_a_claim_whose_hook_fails_leaves_no_latch() -> void:
	var c: Dictionary = AutoDockKit.setup(&"hauler", true)
	var w: SimWorld = c["w"]
	w.store().spawn_tick[c["wreck"]] = -1000000                 # due for expiry in the claim tick's step 10
	AutoDockKit.hold(c, DOCK)
	assert_bool(K.tethered(w, c["wreck"])).is_false()
	assert_bool(_sal(c).dock_spent(0)).is_false()
	assert_bool(AutoDockKit.acting(w)).is_false()               # the claim tick itself is skipped
	AutoDockKit.hold(c, DOCK)
	assert_bool(AutoDockKit.acting(w)).is_true()


# (g) save / restore mid-hold is byte-exact and the latch holds after it.
func test_g_s4_mid_hold_is_byte_exact_and_the_latch_holds() -> void:
	var c: Dictionary = AutoDockKit.setup(&"hauler", true)
	var w: SimWorld = c["w"]
	for _i: int in 5:
		AutoDockKit.hold(c, DOCK)
	var bytes: PackedByteArray = w.serialize()
	var r: SimWorld = SimWorld.deserialize(bytes, WorldTestKit.content(), null)
	assert_array(r.serialize()).is_equal(bytes)
	assert_bool(r._econ.salvage.dock_spent(0)).is_true()
	assert_int(r._econ.salvage.dock_latch[0]).is_equal(c["id"])
	for _k: int in 10:
		AutoDockKit.hold(c, DOCK)
		DockingTestKit.pose(r, c["id"], c["pad"], AutoDockKit.ALT, AutoDockKit.OFF, Vector3.ZERO)
		DockingTestKit.step_piloted(r, 0, DOCK)
		assert_bool(AutoDockKit.acting(r)).is_false()
		assert_bool(r._econ.salvage.dock_spent(0)).is_true()
	assert_array(r.serialize()).is_equal(w.serialize())


# (h) the hooked wreck is delivered while DOCK stays held and no wreck is left: the latch still holds (the clear runs before
# the empty-wreck early return, and only on release), and clears on the release tick.
func test_h_delivery_with_dock_held_keeps_the_latch_until_release() -> void:
	var c: Dictionary = AutoDockKit.setup(&"hauler", true, 20.0)
	var w: SimWorld = c["w"]
	var ref: int = K.put(w, &"refinery", 0, 0, 0.0, 80.0)
	assert_int(ref).is_greater(0)
	AutoDockKit.hold(c, DOCK, 20.0)
	assert_bool(_sal(c).dock_spent(0)).is_true()
	var wreck_id: int = w.store().id_of(c["wreck"])
	for _i: int in 90:
		AutoDockKit.hold(c, DOCK, 20.0)
		assert_bool(_sal(c).dock_spent(0)).is_true()
	assert_bool(w.store().alive(wreck_id)).is_false()           # delivered and freed
	assert_bool(w.store().wrecks.is_empty()).is_true()
	assert_bool(AutoDockKit.acting(w)).is_false()
	AutoDockKit.hold(c, 0, 20.0)
	assert_bool(_sal(c).dock_spent(0)).is_false()


# (i) the player possesses another ship during the hold: the latch is clear on the next tick.
func test_i_possessing_another_ship_clears_the_latch() -> void:
	var c: Dictionary = AutoDockKit.setup(&"hauler", true)
	var w: SimWorld = c["w"]
	var other: int = w.store().id_of(K.put(w, &"dart", 0, 0, 20.0, 1500.0))
	AutoDockKit.hold(c, DOCK)
	assert_bool(_sal(c).dock_spent(0)).is_true()
	assert_bool(DockingTestKit.possess(w, other, 0)).is_true()
	assert_bool(_sal(c).dock_spent(0)).is_false()


func test_the_latch_clears_when_the_ship_stops_holding_dock_even_with_no_wreck_left() -> void:
	var c: Dictionary = AutoDockKit.setup(&"hauler", true)
	var w: SimWorld = c["w"]
	AutoDockKit.hold(c, DOCK)
	w.store().free_slot(c["wreck"], w.tick())                   # no wreck left: the early return must not skip the clear
	assert_bool(w.store().wrecks.is_empty()).is_true()
	AutoDockKit.hold(c, DOCK)
	assert_bool(_sal(c).dock_spent(0)).is_true()
	AutoDockKit.hold(c, 0)
	assert_bool(_sal(c).dock_spent(0)).is_false()


func test_the_latch_bytes_round_trip_and_bad_bytes_are_refused() -> void:
	var c: Dictionary = AutoDockKit.setup(&"hauler", true)
	AutoDockKit.hold(c, DOCK)
	var buf: StreamPeerBuffer = StreamPeerBuffer.new()
	_sal(c).write_state(buf)
	var back: SimWorld = AutoDockKit.setup(&"hauler", true)["w"]
	var rd: StreamPeerBuffer = StreamPeerBuffer.new()
	rd.data_array = buf.data_array
	assert_bool(back._econ.salvage.read_state(rd)).is_true()
	assert_int(back._econ.salvage.dock_latch[0]).is_equal(c["id"])
	var cut: StreamPeerBuffer = StreamPeerBuffer.new()
	cut.data_array = buf.data_array.slice(0, 4)
	assert_bool(back._econ.salvage.read_state(cut)).is_false()


# Two players claim the same wreck on one tick: both claims stand (a claim reserves nothing), step 10 links for the lower slot
# only, and the other press hooks nothing and sets no latch.
func test_two_players_claim_the_same_wreck_on_one_tick() -> void:
	var c: Dictionary = AutoDockKit.setup(&"hauler", true)
	var w: SimWorld = c["w"]
	var fs: int = K.FOUNDRY_SLOT
	var h2: int = K.put(w, &"hauler", fs, 0, 20.0, 0.0)
	assert_bool(DockingTestKit.possess(w, w.store().id_of(h2), fs)).is_true()
	var ss: int = EntityId.slot(c["id"])
	var side: Vector3 = w.store().up[ss].cross(w.store().fwd[ss]).normalized()
	w.store().pos[h2] = w.store().pos[ss] + side * 25.0           # clear of the first hauler, inside the wreck's hook reach
	w.store().up[h2] = w.store().up[ss]
	DockingTestKit.pose(w, c["id"], c["pad"], AutoDockKit.ALT, AutoDockKit.OFF, Vector3.ZERO)
	var inp: PilotInput = PilotInput.new()
	inp.buttons = DOCK
	for pl: int in [0, fs]:
		var _r: CommandResult = w.apply_command(Command.pilot(pl, w.tick() + 1, inp))
	w.step()
	var sal: Salvage = w._econ.salvage
	assert_bool(K.tethered(w, c["wreck"])).is_true()
	assert_int(w.store().link[c["wreck"]]).is_equal(c["id"])    # the lower player slot linked first
	assert_bool(sal.dock_spent(0)).is_true()
	assert_bool(sal.dock_spent(fs)).is_false()
	assert_int(sal.towed_count(h2)).is_equal(0)
