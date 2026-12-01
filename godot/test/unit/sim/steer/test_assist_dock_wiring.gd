extends GdUnitTestSuite
## GD-55 (sim/steer MODULE.md `AssistDock`, AssistStep; sim/salvage MODULE.md W12; PM-07 "held DOCK after a hook"):
## step 4 runs `Assist.auto_dock` for a possessed free ship holding DOCK, skips a player whose press claimed a wreck (and
## while that press stays held), never strips DOCK from the entity slot, and its per-player state survives S4 byte-exact.

const K: GDScript = preload("res://test/unit/sim/salvage/salvage_test_kit.gd")
const DOCK: int = PilotInput.DOCK

func _setup(def: StringName, with_wreck: bool) -> Dictionary:
	return AutoDockKit.setup(def, with_wreck)


func _acting(w: SimWorld) -> bool:
	return AutoDockKit.acting(w)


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
	assert_bool(w._econ.salvage.dock_spent(0)).is_true()
	assert_int(_slot_buttons(w, c["id"]) & DOCK).is_equal(DOCK)  # DOCK stays in the entity slot (W12 edge)


func test_a_held_dock_after_a_hook_stays_off_until_a_fresh_press() -> void:
	var c: Dictionary = _setup(&"hauler", true)
	var w: SimWorld = c["w"]
	DockingTestKit.step_piloted(w, 0, DOCK)
	for _i: int in 5:
		DockingTestKit.step_piloted(w, 0, DOCK)
		assert_bool(_acting(w)).is_false()
	DockingTestKit.step_piloted(w, 0, 0)                        # released: re-armed
	assert_bool(w._econ.salvage.dock_spent(0)).is_false()
	DockingTestKit.step_piloted(w, 0, DOCK)                     # fresh press: no free wreck left in reach, no free slot
	assert_bool(_acting(w)).is_true()


func test_without_a_wreck_auto_dock_acts_on_the_edge_tick() -> void:
	var c: Dictionary = _setup(&"hauler", false)
	var w: SimWorld = c["w"]
	w._econ.docking.pilots.h_pos[0] = Vector3.ZERO
	DockingTestKit.step_piloted(w, 0, DOCK)
	assert_bool(_acting(w)).is_true()
	assert_bool(w._econ.salvage.dock_spent(0)).is_false()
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
	assert_bool(r._econ.salvage.dock_spent(0)).is_true()
	DockingTestKit.step_piloted(r, 0, DOCK)
	assert_bool(r._assist_dock.phase[0] >= LandingController.Phase.TRANSITION).is_false()


func test_bridge_params_carry_the_landing_block() -> void:
	var c: ContentSet = WorldTestKit.content()
	var h: int = WorldTestKit.def_id(&"hauler") - DefRanges.SHIP_BASE
	var d: int = WorldTestKit.def_id(&"dart") - DefRanges.SHIP_BASE
	var patched: Array[BridgeParams] = BridgeParams.table(c, c.rules, 30)
	assert_object(patched[h].landing).is_not_null()             # shipped ap_hauler carries the landing block (CONTENT-9)
	assert_object(patched[d].landing).is_not_null()
	var hk: Array = BridgeParams.autopilot_raw(c, &"ap_hauler")["landing"].keys()
	var dk: Array = BridgeParams.autopilot_raw(c, &"ap_dart")["landing"].keys()
	hk.sort()
	dk.sort()
	assert_array(hk).is_equal(dk)                               # the same key set as the Dart block, no bare fragment
	assert_float(patched[h].landing.hold_speed).is_less(patched[h].ship.v_cruise)   # a tuned value: the Hauler's orbit is inside its cruise


# Side finding 9: an engaged landing whose pad dies gives up (assist_off); it is not re-targeted to another pad.
func test_an_engaged_landing_whose_pad_dies_gives_up_and_is_not_retargeted() -> void:
	var c: Dictionary = _setup(&"hauler", false)
	var w: SimWorld = c["w"]
	var spare: int = DockingTestKit.pad(w, &"pad", 0, 0, 400.0)   # a second friendly pad, far from the ship
	assert_int(spare).is_not_equal(0)
	for _i: int in 3:
		AutoDockKit.hold(c, DOCK)
	assert_bool(_acting(w)).is_true()
	assert_int(w._assist_dock.h_pad[0]).is_equal(c["pad"])
	w._applier.kill(EntityId.slot(c["pad"]))
	DockingTestKit.step_piloted(w, 0, DOCK)                     # the pad dies at the end of this step (the ship is not re-posed from a dead pad)
	DockingTestKit.step_piloted(w, 0, DOCK)
	assert_int(w._assist_dock.flags[0] & 1).is_equal(1)           # assist_off
	assert_int(w._assist_dock.h_pad[0]).is_not_equal(spare)
	DockingTestKit.step_piloted(w, 0, 0)                          # DOCK released: re-armed
	assert_int(w._assist_dock.flags[0] & 1).is_equal(0)
