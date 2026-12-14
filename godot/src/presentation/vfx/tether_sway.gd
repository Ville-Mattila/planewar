class_name TetherSway
extends RefCounted
## Presentation-only sway of `vfx_tether` (07 s6, R0 C3-17): the sim link is rigid and kinematic (wreck 25 m behind, 8 m
## below, critically damped), so the visible swing is a small damped lateral offset of the wreck end driven by the
## Hauler's yaw rate. One critically damped spring per tether id; `GAIN_M_PER_RAD_S` metres of steady-state offset per
## rad/s of yaw, clamped to `MAX_M`. Reduced motion returns 0.

const OMEGA: float = 5.0          ## spring natural frequency, rad/s (time constant 0.2 s)
const GAIN_M_PER_RAD_S: float = 6.0
const MAX_M: float = 4.0
const MAX_DT: float = 0.05

var reduced_motion: bool = false

var _x: Dictionary = {}   ## tether id -> Vector2(offset m, velocity m/s)


## Advances the spring of `id` by `delta` with the Hauler's `yaw_rate` (rad/s, + = turning right); returns the lateral
## offset in metres along the Hauler's right axis.
func step(id: int, yaw_rate: float, delta: float) -> float:
	if reduced_motion:
		return 0.0
	var s: Vector2 = _x.get(id, Vector2.ZERO)
	var dt: float = minf(delta, MAX_DT)
	var target: float = clampf(yaw_rate * GAIN_M_PER_RAD_S, -MAX_M, MAX_M)
	var acc: float = OMEGA * OMEGA * (target - s.x) - 2.0 * OMEGA * s.y
	s.y += acc * dt
	s.x += s.y * dt
	_x[id] = s
	return s.x


## Drops the springs of tethers not in `live_ids`.
func prune(live_ids: PackedInt32Array) -> void:
	for k: int in _x.keys():
		if not live_ids.has(k):
			var _e: bool = _x.erase(k)


func tracked() -> int:
	return _x.size()
