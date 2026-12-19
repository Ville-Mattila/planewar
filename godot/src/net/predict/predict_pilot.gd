class_name PredictPilot extends RefCounted
## What Prediction reads from the own pilot block (04 s3.3, s5.2): the TOWING bit per stamped tick (R0 A-178: the block
## of tick T sets `rate_mult` for ticks > T; 1.0 until the first block at or after POSSESS_ACK; never wire flags bit 6
## or the TETHERED pairs), the newest block's empty tank (04 s5.2: thrust zeroed, the burn-out is not predicted) and the
## boost / flip timers, which correct a reconciled state that disagrees by more than one wire step.

const FIXED_BOOST: int = 8                  ## `fix` bits (above PredictCorrect's FIXED_*)
const FIXED_FLIP: int = 16

var fuel_empty: bool = false
var seen: int = -1                          ## newest block tick taken in
var _floor: int = -1                        # POSSESS_ACK tick: older blocks belong to the previous possession
var _stamp: PackedInt32Array = PackedInt32Array()
var _bit: PackedByteArray = PackedByteArray()


func _init() -> void:
	var _a: int = _stamp.resize(PredictRing.SIZE) | _bit.resize(PredictRing.SIZE)
	_stamp.fill(-1)


func reset(ack_tick: int, empty: bool) -> void:
	_stamp.fill(-1)
	_floor = ack_tick
	seen = ack_tick - 1
	fuel_empty = empty


## The decoder's newest block, stamped `tick` (ignored when not newer, or older than the possession).
func intake(tick: int, blk: PilotBlock) -> void:
	if tick <= seen or tick < _floor or blk == null:
		return
	seen = tick
	_stamp[tick & PredictRing.MASK] = tick
	_bit[tick & PredictRing.MASK] = 1 if blk.towing else 0
	fuel_empty = blk.fuel_ds == 0


## TOWING of the newest block stamped before tick `t`; false before the first one.
func towing_at(t: int) -> bool:
	for k: int in range(t - 1, maxi(_floor, t - PredictRing.SIZE) - 1, -1):
		if _stamp[k & PredictRing.MASK] == k:
			return _bit[k & PredictRing.MASK] != 0
	return false


## Boost phase (and its timer) and flip cooldown of `st` from `blk` when they disagree; returns FIXED_* bits.
func fix(st: ShipState, d: ShipDef, blk: PilotBlock) -> int:
	var fixed: int = 0
	var phase: int = blk.boost_state & 3
	var bt: float = st.boost_time
	var mine: int = PilotBlock.Boost.ACTIVE if bt > 0.0 else (PilotBlock.Boost.READY if bt <= -d.boost_cooldown_s
			else PilotBlock.Boost.COOLDOWN)
	if phase != mine:
		var rem: float = float(blk.boost_state >> 2) / 63.0
		if phase == PilotBlock.Boost.ACTIVE:
			st.boost_time = rem * d.boost_duration_s
		elif phase == PilotBlock.Boost.COOLDOWN:
			st.boost_time = (rem - 1.0) * d.boost_cooldown_s
		else:
			st.boost_time = -d.boost_cooldown_s
		fixed |= FIXED_BOOST
	var f01: float = float(blk.flip_cooldown) / 255.0
	if f01 < 1.0 and d.flip_cooldown_s > 0.0:
		var p01: float = 1.0 if st.flip_time > 0.0 else clampf(1.0 + st.flip_time / d.flip_cooldown_s, 0.0, 1.0)
		if absf(p01 - f01) > 1.5 / 255.0:
			st.flip_time = (f01 - 1.0) * d.flip_cooldown_s
			fixed |= FIXED_FLIP
	return fixed
