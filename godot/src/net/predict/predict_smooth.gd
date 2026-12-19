class_name PredictSmooth extends RefCounted
## Prediction's presentation half (04 s5.2, R0 C1-07): the predicted ticks newest - 1 and newest blended by the physics
## interpolation fraction, plus the visual smoothing offset. A replay that moves the newest predicted position adds
## the old-minus-new shift to the offset (so nothing on screen jumps); the offset decays exponentially with the render
## time that passes (95 % gone after SMOOTH_MS) and is clamped to SMOOTH_CLAMP_M so a real desync stays visible. A
## hard snap resets it. Reused scratch states, no allocation per frame.

const SMOOTH_MS: float = 100.0              ## the offset is 95 % gone after this (time constant SMOOTH_MS / 3)
const SMOOTH_CLAMP_M: float = 3.0           ## the offset never hides more than this

var offset: Vector3 = Vector3.ZERO
var tick_ms: float = 1000.0 / 30.0
var _last_r: float = -1.0
var _a: ShipState = ShipState.new()
var _out: ShipState = ShipState.new()


func reset() -> void:
	offset = Vector3.ZERO
	_last_r = -1.0


## A replay moved the newest predicted position by `shift` (new - old).
func absorb(shift: Vector3) -> void:
	offset = (offset - shift).limit_length(SMOOTH_CLAMP_M)


## The render pose at `alpha` between ring ticks newest - 1 and newest; `_out` untouched when the ring lacks newest.
func render(ring: PredictRing, newest: int, alpha: float) -> ShipState:
	if newest < 0 or not ring.load_ship(newest, _out):
		return _out
	var a: float = clampf(alpha, 0.0, 1.0)
	if ring.load_ship(newest - 1, _a):
		var qa: Quaternion = PredictCorrect.wire_quat(_a.fwd, _a.up)
		var b: Basis = Basis(qa.slerp(PredictCorrect.wire_quat(_out.fwd, _out.up), a))
		_out.p = _a.p.lerp(_out.p, a)
		_out.v = _a.v.lerp(_out.v, a)
		_out.rates = _a.rates.lerp(_out.rates, a)
		_out.fwd = -b.z
		_out.up = b.y
	var r: float = float(newest - 1) + a
	if _last_r >= 0.0 and r > _last_r:
		offset *= exp(-(r - _last_r) * tick_ms * 3.0 / SMOOTH_MS)
	_last_r = r
	_out.p += offset
	return _out
