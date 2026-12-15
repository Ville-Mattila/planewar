class_name QualityDownshift extends RefCounted
## TA-31: the runtime downshift trigger (03 s13). The rolling average frame time (`window_s` 10) exceeding the tier's target
## frame time by `over_factor` (1.25) for `sustain_s` (20) asks for one step down (`quality_tiers.json` `benchmark.downshift`). Frame times are bucketed (0.5 s each) so a feed is O(1)
## and allocation-free. `rearm` after a step: the new tier gets a fresh window. Never steps up (session rule).

const BUCKET_S: float = 0.5
const MAX_SAMPLE_S: float = 1.0     ## a stall (alt-tab, loading hitch) counts as at most this long

var target_fps: int = 60
var window_s: float = 10.0
var over_factor: float = 1.25
var sustain_s: float = 20.0
var over_s: float = 0.0             ## continuous time the rolling average has been over the limit

var _sum: PackedFloat64Array = PackedFloat64Array()
var _cnt: PackedInt32Array = PackedInt32Array()
var _cur: int = 0
var _cur_t: float = 0.0


func _init(p_target_fps: int = 60, b: QualityBenchmarkDef = null) -> void:
	target_fps = p_target_fps
	if b != null:
		window_s = b.downshift_window_s
		over_factor = b.downshift_over_factor
		sustain_s = b.downshift_sustain_s
	var n: int = ceili(window_s / BUCKET_S)
	var _r1: int = _sum.resize(n)
	var _r2: int = _cnt.resize(n)


## Limit on the rolling average frame time in seconds.
func limit_s() -> float:
	return over_factor / float(maxi(target_fps, 1))


## Rolling average frame time in seconds over the last `window_s`; 0.0 with no samples.
func average_s() -> float:
	var s: float = 0.0
	var c: int = 0
	for i: int in _sum.size():
		s += _sum[i]
		c += _cnt[i]
	return s / float(c) if c > 0 else 0.0


## Adds one frame of `dt` seconds; true once when the sustained-overload condition is met.
func feed(dt: float) -> bool:
	var d: float = minf(dt, MAX_SAMPLE_S)
	_cur_t += d
	if _cur_t >= BUCKET_S:
		_cur_t -= BUCKET_S
		_cur = (_cur + 1) % _sum.size()
		_sum[_cur] = 0.0
		_cnt[_cur] = 0
	_sum[_cur] += d
	_cnt[_cur] += 1
	if average_s() > limit_s():
		over_s += d
	else:
		over_s = 0.0
	return over_s >= sustain_s


## Fresh window for `p_target_fps` (called after a step down).
func rearm(p_target_fps: int) -> void:
	target_fps = p_target_fps
	over_s = 0.0
	_sum.fill(0.0)
	_cnt.fill(0)
	_cur = 0
	_cur_t = 0.0
