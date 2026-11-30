extends GdUnitTestSuite
## GD-55 (sim/steer MODULE.md `AssistDock`, AssistStep; sim/salvage MODULE.md W12; PM-07 "held DOCK after a hook"):
## step 4 runs `Assist.auto_dock` for a possessed free ship holding DOCK, skips a player whose press claimed a wreck (and
## while that press stays held), never strips DOCK from the entity slot, and its per-player state survives S4 byte-exact.

const K: GDScript = preload("res://test/unit/sim/salvage/salvage_test_kit.gd")
const DOCK: int = PilotInput.DOCK
const ALT: float = 60.0                  ## over the pad plane: inside auto_dock_radius_m in the pad frame
const OFF: float = 20.0                  ## east of the pad centre


var _hauler_raw: Dictionary = {}


# needs content: ap_hauler has only `landing.auto_launch_fuel01` today, so no Hauler auto-docks in the shipped game. The
# suite gives it the Dart's `landing` block (same ship rule: tail-down, a_thrust >= 2 g) for the duration of each test.
func before_test() -> void:
	var c: ContentSet = WorldTestKit.content()
	var dart: Dictionary = BridgeParams.autopilot_raw(c, &"ap_dart")
	var hauler: Dictionary = BridgeParams.autopilot_raw(c, &"ap_hauler")
	_hauler_raw = hauler["landing"]
	var block: Dictionary = (dart["landing"] as Dictionary).duplicate(true)
	block["auto_launch_fuel01"] = _hauler_raw["auto_launch_fuel01"]
	hauler["landing"] = block


func after_test() -> void:
	BridgeParams.autopilot_raw(WorldTestKit.content(), &"ap_hauler")["landing"] = _hauler_raw


# A pad, a possessed `def` ship OFF east of it at ALT, and (with_wreck) a free wreck beside the ship, in hook reach.
func _setup(def: StringName, with_wreck: bool) -> Dictionary:
	var w: SimWorld = K.world()
	var pad: int = DockingTestKit.pad(w)
	var id: int = DockingTestKit.ship_over(w, def, 0, 0, pad, ALT, OFF)
	var wreck: int = 0
	if with_wreck:
		wreck = K.wreck_at(w, &"dart", 60.0, w.store().pos[EntityId.slot(id)] + w.store().up[EntityId.slot(id)] * 2.0)
	assert_bool(DockingTestKit.possess(w, id)).is_true()
	DockingTestKit.pose(w, id, pad, ALT, OFF, Vector3.ZERO)      # the possess step moved it
	return {"w": w, "id": id, "wreck": wreck, "pad": pad}


func _acting(w: SimWorld) -> bool:
	return w._assist_dock.phase[0] >= LandingController.Phase.TRANSITION


func _slot_buttons(w: SimWorld, id: int) -> int:
	return w._inputs.e_buttons[EntityId.slot(id)]


func test_a_claimed_press_hooks_the_wreck_and_auto_dock_does_not_act() -> void:
	var c: Dictionary = _setup(&"hauler", true)
	var w: SimWorld = c["w"]
	w._econ.docking.pilots.h_pos[0] = Vector3.ZERO
	DockingTestKit.step_piloted(w, 0, DOCK)                     # the edge tick
	assert_vector(w._econ.docking.pilots.h_pos[0]).is_equal(Vector3.ZERO)   # no assist tick recorded
	assert_bool(K.tethered(w, c["wreck"])).is_true()
	assert_bool(_acting(w)).is_false()
	assert_int(w._assist_dock.spent[0]).is_equal(1)
	assert_int(_slot_buttons(w, c["id"]) & DOCK).is_equal(DOCK)  # DOCK stays in the entity slot (W12 edge)


func test_a_held_dock_after_a_hook_stays_off_until_a_fresh_press() -> void:
	var c: Dictionary = _setup(&"hauler", true)
	var w: SimWorld = c["w"]
	DockingTestKit.step_piloted(w, 0, DOCK)
	for _i: int in 5:
		DockingTestKit.step_piloted(w, 0, DOCK)
		assert_bool(_acting(w)).is_false()
	DockingTestKit.step_piloted(w, 0, 0)                        # released: re-armed
	assert_int(w._assist_dock.spent[0]).is_equal(0)
	DockingTestKit.step_piloted(w, 0, DOCK)                     # fresh press: no free wreck left in reach, no free slot
	assert_bool(_acting(w)).is_true()


func test_without_a_wreck_auto_dock_acts_on_the_edge_tick() -> void:
	var c: Dictionary = _setup(&"hauler", false)
	var w: SimWorld = c["w"]
	w._econ.docking.pilots.h_pos[0] = Vector3.ZERO
	DockingTestKit.step_piloted(w, 0, DOCK)
	assert_bool(_acting(w)).is_true()
	assert_int(w._assist_dock.spent[0]).is_equal(0)
	assert_int(_slot_buttons(w, c["id"]) & DOCK).is_equal(DOCK)
	assert_vector(w._econ.docking.pilots.h_pos[0]).is_not_equal(Vector3.ZERO)   # note_assist stamped the acting tick
	assert_float(w._inputs.e_thrust[EntityId.slot(c["id"])]).is_not_equal(0.0)


func test_a_dart_has_no_tow_slot_so_auto_dock_acts_and_nothing_is_hooked() -> void:
	var c: Dictionary = _setup(&"dart", true)
	var w: SimWorld = c["w"]
	DockingTestKit.step_piloted(w, 0, DOCK)
	assert_bool(_acting(w)).is_true()
	assert_bool(K.tethered(w, c["wreck"])).is_false()


func test_no_dock_no_assist() -> void:
	var c: Dictionary = _setup(&"hauler", false)
	var w: SimWorld = c["w"]
	DockingTestKit.step_piloted(w, 0, 0)
	assert_bool(_acting(w)).is_false()


func test_s4_mid_assist_restore_is_byte_exact() -> void:
	var c: Dictionary = _setup(&"hauler", false)
	var w: SimWorld = c["w"]
	for _i: int in 20:
		DockingTestKit.step_piloted(w, 0, DOCK)
	assert_bool(_acting(w)).is_true()
	var bytes: PackedByteArray = w.serialize()
	var r: SimWorld = SimWorld.deserialize(bytes, WorldTestKit.content(), null)
	assert_array(r.serialize()).is_equal(bytes)
	assert_array(r._assist_dock.phase).is_equal(w._assist_dock.phase)
	for _k: int in 40:
		DockingTestKit.step_piloted(w, 0, DOCK)
		DockingTestKit.step_piloted(r, 0, DOCK)
	assert_array(r.serialize()).is_equal(w.serialize())


func test_s4_keeps_a_spent_press_spent() -> void:
	var c: Dictionary = _setup(&"hauler", true)
	var w: SimWorld = c["w"]
	DockingTestKit.step_piloted(w, 0, DOCK)
	DockingTestKit.step_piloted(w, 0, DOCK)
	var r: SimWorld = SimWorld.deserialize(w.serialize(), WorldTestKit.content(), null)
	assert_int(r._assist_dock.spent[0]).is_equal(1)
	DockingTestKit.step_piloted(r, 0, DOCK)
	assert_bool(r._assist_dock.phase[0] >= LandingController.Phase.TRANSITION).is_false()


func test_bridge_params_carry_the_landing_block() -> void:
	var table: Array[BridgeParams] = BridgeParams.table(DockingTestKit.content(), WorldTestKit.content().rules, 30)
	var n: int = 0
	for bp: BridgeParams in table:
		if bp != null and bp.landing != null:
			n += 1
	assert_int(n).is_greater(0)
