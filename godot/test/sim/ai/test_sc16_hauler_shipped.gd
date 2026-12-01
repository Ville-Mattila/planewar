extends GdUnitTestSuite
## CONTENT-9 closed loop: the shipped `ap_hauler.landing` block (BridgeParams.table of the real content, the loader the
## game uses; no ai09 fixture, no AutoDockKit patch) drives Assist.auto_dock through the SC-16 rig. A possessed Hauler
## holding DOCK inside the auto-dock radius must touch down tail-down within the R0 B.5 limits, inside a tick budget.

const RUNS: int = 50
## bounded: 90 s of sim time per approach. The Dart on this rig worst-cases 42.5 s (fast) / 38 s (slow); the Hauler 61 s / 56 s.
const MAX_TICKS_S: float = 90.0


static func _hauler_index(c: ContentSet) -> int:
	return WorldTestKit.def_id(&"hauler") - DefRanges.SHIP_BASE


func _rig(c: ContentSet) -> AssistDockRig:
	var h: int = _hauler_index(c)
	var ship: ShipDef = null
	for d: ShipDef in c.ships:
		if d.id == &"hauler":
			ship = d
	assert_object(ship).is_not_null()
	var bp: BridgeParams = BridgeParams.table(c, c.rules, c.rules.tick_hz)[h]
	assert_object(bp.landing).is_not_null()
	var rig: AssistDockRig = AssistDockRig.new(ship, c.flight_common, c.rules)
	rig.prm = bp.landing
	rig.g = bp.gains
	return rig


func _runs(lo: float, hi: float, seed_value: int) -> void:
	var c: ContentSet = WorldTestKit.content()
	var rig: AssistDockRig = _rig(c)
	var rng: Rng = Rng.new(seed_value)
	var landed: int = 0
	var worst_sink: float = 0.0
	var worst_tilt: float = 0.0
	var worst_ticks: int = 0
	var fails: PackedStringArray = PackedStringArray()
	for k: int in RUNS:
		var o: DockLawRig.Outcome = rig.run(rig.assist_start(rng, lo, hi))
		if o == DockLawRig.Outcome.LANDED:
			landed += 1
			worst_sink = maxf(worst_sink, rig.touchdown.x)
			worst_tilt = maxf(worst_tilt, rig.touchdown.z)
			worst_ticks = maxi(worst_ticks, rig.ticks)
			if rig.assist_ticks == 0:
				var _b: bool = fails.push_back("run %d never assisted" % k)
		else:
			var _f: bool = fails.push_back("run %d outcome %d td %s ticks %d" % [k, o, rig.touchdown, rig.ticks])
	print("CONTENT-9 hauler shipped %.0f-%.0f m/s landed %d/%d worst sink %.2f tilt %.1f ticks %d (%.1f s)"
		% [lo, hi, landed, RUNS, worst_sink, worst_tilt, worst_ticks, float(worst_ticks) / float(c.rules.tick_hz)])
	assert_int(landed).override_failure_message("; ".join(fails)).is_equal(RUNS)
	assert_float(worst_sink).is_less_equal(c.flight_common.landing_safe_v_vert)
	assert_float(worst_tilt).is_less_equal(c.flight_common.landing_safe_pitch_deg)
	assert_float(float(worst_ticks)).is_less_equal(MAX_TICKS_S * float(c.rules.tick_hz))


func test_hauler_docks_on_shipped_landing_at_fast_approach() -> void:
	_runs(40.0, 110.0, 2601)   # clamped to the Hauler's v_cruise 45 by assist_start


func test_hauler_docks_on_shipped_landing_when_slow() -> void:
	_runs(0.0, 20.0, 2602)
