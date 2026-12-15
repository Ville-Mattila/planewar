class_name TetherSway
extends RefCounted
## Presentation-only sway of `vfx_tether` (07 s6, R0 C3-17): the sim link is rigid and kinematic (wreck 25 m behind, 8 m
## below, critically damped), so the visible swing is a small damped lateral offset of the wreck end driven by the
## Hauler's yaw rate. One critically damped spring per tether id (parallel packed arrays, no per-frame allocation);
## `GAIN_M_PER_RAD_S` metres of steady-state offset per rad/s of yaw, clamped to `MAX_M`. Reduced motion returns 0.
## At `MAX_TRACKED` springs the one not stepped for longest is replaced.

const OMEGA: float = 5.0          ## spring natural frequency, rad/s (time constant 0.2 s)
const GAIN_M_PER_RAD_S: float = 6.0
const MAX_M: float = 4.0
const MAX_DT: float = 0.05
const MAX_TRACKED: int = 64

var reduced_motion: bool = false

var _ids: PackedInt32Array = PackedInt32Array()
var _off: PackedFloat32Array = PackedFloat32Array()
var _vel: PackedFloat32Array = PackedFloat32Array()
var _stamp: PackedInt32Array = PackedInt32Array()
var _n: int = 0
var _clock: int = 0


## Advances the spring of `id` by `delta` with the Hauler's `yaw_rate` (rad/s, + = turning right); returns the lateral
## offset in metres along the Hauler's right axis.
func step(id: int, yaw_rate: float, delta: float) -> float:
	if reduced_motion:
		return 0.0
	var i: int = _slot(id)
	var dt: float = minf(delta, MAX_DT)
	var target: float = clampf(yaw_rate * GAIN_M_PER_RAD_S, -MAX_M, MAX_M)
	var acc: float = OMEGA * OMEGA * (target - _off[i]) - 2.0 * OMEGA * _vel[i]
	_vel[i] += acc * dt
	_off[i] += _vel[i] * dt
	_stamp[i] = _next_stamp()
	return _off[i]


func _next_stamp() -> int:
	_clock += 1
	return _clock


func _slot(id: int) -> int:
	for i: int in _n:
		if _ids[i] == id:
			return i
	if _n < MAX_TRACKED:
		var _a: bool = _ids.push_back(id)
		var _b: bool = _off.push_back(0.0)
		var _c: bool = _vel.push_back(0.0)
		var _d: bool = _stamp.push_back(0)
		_n += 1
		return _n - 1
	var oldest: int = 0
	for i: int in _n:
		if _stamp[i] < _stamp[oldest]:
			oldest = i
	_ids[oldest] = id
	_off[oldest] = 0.0
	_vel[oldest] = 0.0
	return oldest


## Drops the springs of tethers not in `live_ids` (swap-remove, no allocation).
func prune(live_ids: PackedInt32Array) -> void:
	var i: int = 0
	while i < _n:
		if live_ids.has(_ids[i]):
			i += 1
			continue
		var last: int = _n - 1
		_ids[i] = _ids[last]
		_off[i] = _off[last]
		_vel[i] = _vel[last]
		_stamp[i] = _stamp[last]
		var _r1: int = _ids.resize(last)
		var _r2: int = _off.resize(last)
		var _r3: int = _vel.resize(last)
		var _r4: int = _stamp.resize(last)
		_n = last


func tracked() -> int:
	return _n
