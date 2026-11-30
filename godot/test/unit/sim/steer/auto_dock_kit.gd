class_name AutoDockKit extends RefCounted
## GD-55 fixtures: a pad, a possessed ship OFF east of it, optionally a free wreck beside the ship (in hook reach), and the
## Hauler `landing` block the shipped autopilots def lacks (needs content: ap_hauler has only `auto_launch_fuel01`).

const K: GDScript = preload("res://test/unit/sim/salvage/salvage_test_kit.gd")
const DOCK: int = PilotInput.DOCK
const ALT: float = 60.0                  ## over the pad plane: inside auto_dock_radius_m in the pad frame
const OFF: float = 20.0                  ## east of the pad centre


## Gives ap_hauler the Dart's `landing` block (same ship rule); returns the original block for `unpatch_hauler`.
static func patch_hauler() -> Dictionary:
	var c: ContentSet = WorldTestKit.content()
	var dart: Dictionary = BridgeParams.autopilot_raw(c, &"ap_dart")
	var hauler: Dictionary = BridgeParams.autopilot_raw(c, &"ap_hauler")
	var orig: Dictionary = hauler["landing"]
	var block: Dictionary = (dart["landing"] as Dictionary).duplicate(true)
	block["auto_launch_fuel01"] = orig["auto_launch_fuel01"]
	hauler["landing"] = block
	return orig


static func unpatch_hauler(orig: Dictionary) -> void:
	BridgeParams.autopilot_raw(WorldTestKit.content(), &"ap_hauler")["landing"] = orig


## {"w", "id", "wreck", "pad"}; the ship is possessed by player 0 and posed `alt` over the pad, OFF east of it.
static func setup(def: StringName, with_wreck: bool, alt: float = ALT) -> Dictionary:
	var w: SimWorld = K.world()
	var pad: int = DockingTestKit.pad(w)
	var id: int = DockingTestKit.ship_over(w, def, 0, 0, pad, alt, OFF)
	var wreck: int = 0
	if with_wreck:
		var s: int = EntityId.slot(id)
		wreck = K.wreck_at(w, &"dart", 60.0, w.store().pos[s] + w.store().up[s] * 2.0)
	var took: bool = DockingTestKit.possess(w, id)
	assert(took)
	DockingTestKit.pose(w, id, pad, alt, OFF, Vector3.ZERO)      # the possess step moved it
	return {"w": w, "id": id, "wreck": wreck, "pad": pad}


## True when the landing law of player 0 has taken over (phase >= TRANSITION).
static func acting(w: SimWorld) -> bool:
	return w._assist_dock.phase[0] >= LandingController.Phase.TRANSITION


## One piloted step; the ship is re-posed first so a held hover does not fall onto the pad.
static func hold(c: Dictionary, buttons: int, alt: float = ALT) -> void:
	DockingTestKit.pose(c["w"], c["id"], c["pad"], alt, OFF, Vector3.ZERO)
	DockingTestKit.step_piloted(c["w"], 0, buttons)
