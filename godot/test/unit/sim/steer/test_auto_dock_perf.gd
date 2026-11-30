extends GdUnitTestSuite
## timing: runaway guards only (R0 B.17 A-97)
## GD-55 perf note (03 s4.2 step 4 row): the held-DOCK path of `AutoDock.step` (pad scan, `PadQueries.occupant`, one
## `Assist.auto_dock`) per call, 40 structures and 24 ships in the world, DOCK held, the landing engaged. Printed; the bound is a guard.

const CALLS: int = 2000
const BOUND_US: float = 250.0

var _orig: Dictionary = {}


func before_test() -> void:
	_orig = AutoDockKit.patch_hauler()


func after_test() -> void:
	AutoDockKit.unpatch_hauler(_orig)


func test_held_path_cost_per_call() -> void:
	var c: Dictionary = AutoDockKit.setup(&"dart", false)
	var w: SimWorld = c["w"]
	for k: int in 40:
		var _s: int = AutoDockKit.K.put(w, &"pad", 0, 0, 0.0, 500.0 + float(k) * 60.0)
	for k: int in 24:
		var _s: int = AutoDockKit.K.put(w, &"dart", 1, 1, 20.0, -500.0 - float(k) * 40.0)
	AutoDockKit.hold(c, AutoDockKit.DOCK)
	var s: int = EntityId.slot(c["id"])
	var bp: BridgeParams = w._bridge[w.store().def_id[s] - DefRanges.SHIP_BASE]
	w._inputs.e_buttons[s] = AutoDockKit.DOCK
	var best: float = INF
	for _b: int in 6:
		var t0: int = Time.get_ticks_usec()
		for _i: int in CALLS:
			w._assist_dock.step(0, c["id"], s, w._inputs, bp)
		best = minf(best, float(Time.get_ticks_usec() - t0) / float(CALLS))
	print("GD-55 perf: AutoDock.step held path %.1f us/call (best of 6 x %d, 40 pads, 24 ships)" % [best, CALLS])
	assert_float(best).is_less(BOUND_US)
