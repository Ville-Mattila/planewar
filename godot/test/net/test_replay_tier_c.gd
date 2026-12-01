extends GdUnitTestSuite
## NET-52: ReplayWriter.slow_c (04 s13.1, R0 B.12 A-77). Tier-C-class defs (structures; Harvesters) are written at most every
## 6th tick (every 2nd written frame) when the option is on; the file shrinks; R2 (0.5 m) holds at every written tick for
## both settings; with the option off the bytes equal the default writer's.

const TICKS: int = 1500
const TOL_M: float = 0.5

static var _off: ReplayRig = null
static var _on: ReplayRig = null


func _make(slow: bool) -> ReplayRig:
	var rig: ReplayRig = ReplayRig.new()
	rig.build(Vector3i(10, 30, 80), Vector3i(8, 15, 20), 3, 5)
	rig.writer.slow_c = slow
	var _r: int = rig.writer.slow_def.resize(SnapRig.DEF_BOMB + 1)
	rig.writer.slow_def[SnapRig.DEF_STRUCTURE] = 1
	rig.run(TICKS, 3)
	return rig


func _rigs() -> void:
	if _off == null:
		_off = _make(false)
		_on = _make(true)


## Worst position error at every written tick; fills `gaps` with the tick gap between writes of each structure slot.
func _scan(rig: ReplayRig, gaps: PackedInt32Array) -> float:
	var r: ReplayReader = rig.new_reader()
	assert_int(r.open_bytes(rig.file)).is_equal(ReplayFormat.Status.OK)
	var last: PackedInt32Array = PackedInt32Array()
	var _n: int = last.resize(rig.snap.frame.count)
	last.fill(-1)
	var worst: float = 0.0
	var k: int = 0
	while not r.at_end():
		var t: int = r.peek_tick()
		var type: int = r.next_frame()
		if type != ReplayFormat.FrameType.DELTA and type != ReplayFormat.FrameType.KEYFRAME:
			continue
		var f: BaselineFrame = r.current()
		for i: int in rig.snap.frame.count:
			if rig.snap.kind[i] == SnapRig.Kind.STRUCTURE and f.present[i] != 0 and f.etick[i] == t:
				if last[i] >= 0 and type == ReplayFormat.FrameType.DELTA:
					var _p: bool = gaps.push_back(t - last[i])
				last[i] = t if type == ReplayFormat.FrameType.DELTA else -1      # a keyframe always carries every slot
		if k < rig.saved_ticks.size() and rig.saved_ticks[k] == t:
			worst = maxf(worst, rig.max_error(r, k))
			k += 1
	assert_int(k).is_equal(rig.saved_ticks.size())
	return worst


func test_option_off_is_default_bytes() -> void:
	_rigs()
	var plain: ReplayRig = ReplayRig.new()
	plain.build(Vector3i(10, 30, 80), Vector3i(8, 15, 20), 3, 5)
	plain.run(TICKS, 3)
	assert_bool(plain.file == _off.file).is_true()


func test_r2_holds_for_both_settings() -> void:
	_rigs()
	var g: PackedInt32Array = PackedInt32Array()
	assert_float(_scan(_off, g)).is_less(TOL_M)
	assert_float(_scan(_on, g)).is_less(TOL_M)


func test_tier_c_class_at_most_every_6th_tick_and_file_shrinks() -> void:
	_rigs()
	var gaps_off: PackedInt32Array = PackedInt32Array()
	var gaps_on: PackedInt32Array = PackedInt32Array()
	var _a: float = _scan(_off, gaps_off)
	var _b: float = _scan(_on, gaps_on)
	assert_int(gaps_on.size()).is_greater(0)
	assert_int(gaps_on.size()).is_less(gaps_off.size())
	for g: int in gaps_on:
		assert_int(g).is_greater_equal(2 * ReplayFormat.SNAPSHOT_EVERY)
	assert_int(_on.written_bytes).is_less(_off.written_bytes)
	assert_int(_on.writer.deferred).is_equal(0)
