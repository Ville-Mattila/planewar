class_name PerfOverlayWindow extends RefCounted
## Pure sampling window for the F3 perf overlay (03 s12.1; TA-32). Measures the wall-clock interval between frames
## (average and worst) and closes a window once `period_s` of wall-clock time has passed since it opened (not summed
## engine delta, which is clamped at very low fps). The overlay calls `reset()` each time it is shown.

var period_s: float = 1.0
var windows_done: int = 0
var last_avg_ms: float = -1.0
var last_worst_ms: float = -1.0
var _start_usec: int = 0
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
	_last_usec = -1
	_sum_ms = 0.0
	_count = 0
	_worst_ms = 0.0


## One frame at `now_usec` (Time.get_ticks_usec). Returns true when this frame closed a window.
func step(now_usec: int) -> bool:
	if _last_usec < 0:
		_start_usec = now_usec
		_last_usec = now_usec
		return false
	var dt_ms: float = float(now_usec - _last_usec) / 1000.0
	_last_usec = now_usec
	_sum_ms += dt_ms
	_count += 1
	_worst_ms = maxf(_worst_ms, dt_ms)
	if now_usec - _start_usec < roundi(period_s * 1000000.0):
		return false
	last_avg_ms = _sum_ms / float(_count)
	last_worst_ms = _worst_ms
	windows_done += 1
	_start_usec = now_usec
	_sum_ms = 0.0
	_count = 0
	_worst_ms = 0.0
	return true
