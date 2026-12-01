extends GdUnitTestSuite
## NET-52: ReplayWriter.tier_c_every (04 s13.1, R0 B.12 A-77) and invariant R2b of net/replay/MODULE.md. Entities whose def is in
## tier_c_defs (structures, Harvesters) are written at most every `tier_c_every` ticks (strict: gap >= every between a write and the next
## DELTA write of a slot; a keyframe and a slot's first frame are always written and restart the interval). Between writes hp lags the
## live value by < every ticks and `position_of` stays within 0.5 m (R2's bound). Off (0) equals the default writer's bytes and
## R2 holds as written. The flagged class here includes movers slowed to Harvester speed (about 6-14 m/s) so the position
## bound is exercised on a class that moves, not only on structures.

const TICKS: int = 1500
const TOL_M: float = 0.5
const EVERY: int = 6

static var _off: ReplayRig = null
static var _on: ReplayRig = null


func _make(every: int) -> ReplayRig:
	var rig: ReplayRig = ReplayRig.new()
	rig.build(Vector3i(10, 30, 80), Vector3i(8, 15, 20), 3, 5)
	for i: int in rig.snap.frame.count:
		if rig.snap.kind[i] == SnapRig.Kind.MOVER:
			rig.snap.omega[i] *= 0.1                       # 60-140 m/s -> 6-14 m/s, Harvester speed
	rig.writer.tier_c_every = every
	var _r: int = rig.writer.tier_c_defs.resize(SnapRig.DEF_BOMB + 1)
	rig.writer.tier_c_defs[SnapRig.DEF_STRUCTURE] = 1
	rig.writer.tier_c_defs[SnapRig.DEF_SHIP] = 1
	rig.run(TICKS, 1)
	return rig


func _rigs() -> void:
	if _off == null:
		_off = _make(0)
		_on = _make(EVERY)


## Reads the file; returns the worst position error over every written tick. `gaps` gets every tick gap between two writes of
## a flagged slot (keyframes included), `lag_bad` counts hp values that are not the live value of a tick in [t - lag, t].
func _scan(rig: ReplayRig, lag_ticks: int, gaps: PackedInt32Array, lag_bad: PackedInt32Array) -> float:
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
			if rig.snap.kind[i] == SnapRig.Kind.BOMB:
				continue
			if type == ReplayFormat.FrameType.KEYFRAME:
				assert_bool(f.present[i] != 0 and f.etick[i] == t).is_true()     # a keyframe carries every slot
			if f.present[i] != 0 and f.etick[i] == t:
				if last[i] >= 0 and type == ReplayFormat.FrameType.DELTA:      # a KEYFRAME may come earlier; it restarts the interval
					var _p: bool = gaps.push_back(t - last[i])
				last[i] = t
		worst = maxf(worst, rig.max_error(r, t - 1))       # save_every 1: saved index = tick - 1, so every written tick is checked
		lag_bad[0] += _hp_lag_violations(rig, r, t - 1, lag_ticks)
		k += 1
	assert_int(k).is_greater(TICKS / 4)                    # frames are written whenever something changed (bombs fall under dead reckoning)
	return worst


## Slots whose decoded hp byte is none of the live hp values of save indices k - lag_ticks .. k (+-1 byte).
func _hp_lag_violations(rig: ReplayRig, r: ReplayReader, k: int, lag_ticks: int) -> int:
	var f: BaselineFrame = r.current()
	var bad: int = 0
	for i: int in rig.snap.frame.count:
		if rig.snap.kind[i] == SnapRig.Kind.BOMB:
			continue
		var ok: bool = false
		for j: int in range(maxi(k - lag_ticks, 0), k + 1):
			if absi(int(f.hp[i]) - roundi(rig.saved_hp[j][i] * 255.0)) <= 1:
				ok = true
		bad += 0 if ok else 1
	return bad


func test_option_off_is_default_bytes() -> void:
	_rigs()
	var plain: ReplayRig = ReplayRig.new()
	plain.build(Vector3i(10, 30, 80), Vector3i(8, 15, 20), 3, 5)
	for i: int in plain.snap.frame.count:
		if plain.snap.kind[i] == SnapRig.Kind.MOVER:
			plain.snap.omega[i] *= 0.1
	plain.run(TICKS, 1)
	assert_bool(plain.file == _off.file).is_true()


func test_r2_position_and_hp_equal_with_option_off() -> void:
	_rigs()
	var gaps: PackedInt32Array = PackedInt32Array()
	var bad: PackedInt32Array = PackedInt32Array([0])
	assert_float(_scan(_off, 0, gaps, bad)).is_less(TOL_M)
	assert_int(bad[0]).is_equal(0)


func test_r2b_position_within_bound_and_hp_lag_with_option_on() -> void:
	_rigs()
	var gaps: PackedInt32Array = PackedInt32Array()
	var bad: PackedInt32Array = PackedInt32Array([0])
	assert_float(_scan(_on, EVERY - 1, gaps, bad)).is_less(TOL_M)
	assert_int(bad[0]).is_equal(0)


func test_r2b_strict_cadence_and_file_shrinks() -> void:
	_rigs()
	var gaps_off: PackedInt32Array = PackedInt32Array()
	var gaps_on: PackedInt32Array = PackedInt32Array()
	var bad: PackedInt32Array = PackedInt32Array([0])
	var _a: float = _scan(_off, 0, gaps_off, bad)
	var _b: float = _scan(_on, EVERY - 1, gaps_on, bad)
	assert_int(gaps_on.size()).is_greater(0)
	assert_int(gaps_on.size()).is_less(gaps_off.size())
	for g: int in gaps_on:                         # strict: a keyframe restarts the interval, so no short gap follows it
		assert_int(g).is_greater_equal(EVERY)
	assert_int(_on.written_bytes).is_less(_off.written_bytes)
	assert_int(_on.writer.deferred).is_equal(0)
