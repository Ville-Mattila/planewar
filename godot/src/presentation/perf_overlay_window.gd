class_name PerfOverlayWindow extends RefCounted
## Pure sampling window for the F3 perf overlay (03 s12.1; TA-32). Measures the wall-clock interval between frames
## (average and worst over the window) and closes a window every `period_s`. The overlay feeds it only while visible;
## `reset()` is called while hidden, so nothing is measured or sampled then.

var period_s: float = 1.0
var windows_done: int = 0
var last_avg_ms: float = -1.0
var last_worst_ms: float = -1.0
var _acc_s: float = 0.0
var _last_usec: int = -1
var _sum_ms: float = 0.0
var _count: int = 0
var _worst_ms: float = 0.0


func _init(p_period_s: float = 1.0) -> void:
	period_s = p_period_s


func reset() -> void:
	windows_done = 0
	last_avg_ms = -1.0
	last_worst_ms = -1.0
	_acc_s = 0.0
	_last_usec = -1
	_sum_ms = 0.0
	_count = 0
	_worst_ms = 0.0


## One frame at `now_usec` (Time.get_ticks_usec) after `delta_s`. Returns true when this frame closed a window.
func step(now_usec: int, delta_s: float) -> bool:
	if _last_usec >= 0:
		var dt_ms: float = float(now_usec - _last_usec) / 1000.0
		_sum_ms += dt_ms
		_count += 1
		_worst_ms = maxf(_worst_ms, dt_ms)
	_last_usec = now_usec
	_acc_s += delta_s
	if _acc_s < period_s:
		return false
	last_avg_ms = _sum_ms / float(_count) if _count > 0 else 0.0
	last_worst_ms = _worst_ms
	windows_done += 1
	_acc_s = 0.0
	_sum_ms = 0.0
	_count = 0
	_worst_ms = 0.0
	return true
