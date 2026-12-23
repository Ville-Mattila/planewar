class_name PredictRing extends RefCounted
## Prediction's history (04 s5.2): for the last SIZE predicted ticks, slot = tick & MASK, the ship state at the END of
## the tick, the input of the tick in its 8-byte wire form (an input ring of SIZE x 8 B, PilotWire), the DOCK claim of
## the tick and the auto-dock landing record. Ship floats are stored in float32 arrays exactly as the server's
## EntityStore holds them between ticks (ShipMotion copies in and out of the same layout), so a replay from a ring
## entry repeats the server's rounding bit for bit. Allocation-free after `_init`.

const SIZE: int = 64
const MASK: int = SIZE - 1
const EMPTY: int = -1
const LF_OFF: int = 1                       ## landing flags: LandingState.assist_off
const LF_NEAR: int = 2                      ## LandingState.assist_near

var tick: PackedInt32Array = PackedInt32Array()          ## tick held by each slot, EMPTY when none
var p: PackedVector3Array = PackedVector3Array()
var v: PackedVector3Array = PackedVector3Array()
var fwd: PackedVector3Array = PackedVector3Array()
var up: PackedVector3Array = PackedVector3Array()
var rates: PackedVector3Array = PackedVector3Array()
var boost_time: PackedFloat32Array = PackedFloat32Array()
var flip_time: PackedFloat32Array = PackedFloat32Array()
var input: PackedByteArray = PackedByteArray()           ## SIZE x PilotWire.BYTES
var itick: PackedInt32Array = PackedInt32Array()         ## tick whose input each slot holds, EMPTY when none
var real: PackedByteArray = PackedByteArray()            ## 1 = a pilot input the client sent; 0 = neutral (before the first input)
var claim: PackedInt64Array = PackedInt64Array()         ## wreck EntityId the tick's DOCK edge claims (A-165), 0 none
var phase: PackedByteArray = PackedByteArray()           ## landing record (AutoDock's per-player arrays, one per tick)
var attempts: PackedByteArray = PackedByteArray()
var abort: PackedByteArray = PackedByteArray()
var lflags: PackedByteArray = PackedByteArray()
var bearing: PackedVector3Array = PackedVector3Array()
var mark: PackedVector3Array = PackedVector3Array()
var ga_dir: PackedVector3Array = PackedVector3Array()
var integ: PackedVector3Array = PackedVector3Array()
var pad: PackedInt64Array = PackedInt64Array()           ## the landing's pad EntityId, 0 none


func _init() -> void:
	var e: int = tick.resize(SIZE) | p.resize(SIZE) | v.resize(SIZE) | fwd.resize(SIZE) | up.resize(SIZE) | rates.resize(SIZE)
	e |= boost_time.resize(SIZE) | flip_time.resize(SIZE) | input.resize(SIZE * PilotWire.BYTES) | itick.resize(SIZE) | real.resize(SIZE)
	e |= claim.resize(SIZE) | phase.resize(SIZE) | attempts.resize(SIZE) | abort.resize(SIZE) | lflags.resize(SIZE)
	e |= bearing.resize(SIZE) | mark.resize(SIZE) | ga_dir.resize(SIZE) | integ.resize(SIZE) | pad.resize(SIZE)
	assert(e == OK)
	clear()


func clear() -> void:
	tick.fill(EMPTY)
	itick.fill(EMPTY)
	real.fill(0)
	claim.fill(0)
	input.fill(0)


func has(t: int) -> bool:
	return t >= 0 and tick[t & MASK] == t


## True when the pilot sent the input of tick `t` (not a neutral gap tick).
func sent(t: int) -> bool:
	return t >= 0 and itick[t & MASK] == t and real[t & MASK] != 0


## Stores `st` as the state at the end of tick `t` (the slot's claim, input and landing record are kept).
func save_ship(t: int, st: ShipState) -> void:
	var k: int = t & MASK
	tick[k] = t
	p[k] = st.p
	v[k] = st.v
	fwd[k] = st.fwd
	up[k] = st.up
	rates[k] = st.rates
	boost_time[k] = st.boost_time
	flip_time[k] = st.flip_time


## Loads the state of tick `t` into `st`; false (st untouched) when the ring does not hold `t`.
func load_ship(t: int, st: ShipState) -> bool:
	if not has(t):
		return false
	var k: int = t & MASK
	st.p = p[k]
	st.v = v[k]
	st.fwd = fwd[k]
	st.up = up[k]
	st.rates = rates[k]
	st.boost_time = boost_time[k]
	st.flip_time = flip_time[k]
	return true


## Files the input of tick `t` (wire form) and whether the pilot sent it; a new tick starts without a claim.
func set_input(t: int, inp: PilotInput, by_pilot: bool) -> void:
	var k: int = t & MASK
	var _w: int = PilotWire.write_into(input, k * PilotWire.BYTES, inp, t)
	itick[k] = t
	real[k] = 1 if by_pilot else 0
	claim[k] = 0


## The input of tick `t` into `out` (neutral when the ring holds no input for `t`).
func input_of(t: int, out: PilotInput) -> void:
	var k: int = t & MASK
	if t < 0 or itick[k] != t:
		out.thrust = 0.0
		out.pitch = 0.0
		out.yaw = 0.0
		out.roll = 0.0
		out.buttons = 0
		return
	var _p: PilotInput = PilotWire.from_wire(input, k * PilotWire.BYTES, out)


## Buttons of tick `t`'s input, 0 when the ring holds no input for `t`.
func buttons_of(t: int) -> int:
	var k: int = t & MASK
	if t < 0 or itick[k] != t:
		return 0
	return input[k * PilotWire.BYTES + 4] & PilotWire.BUTTONS_MASK


func save_landing(t: int, ls: LandingState, pad_id: int) -> void:
	var k: int = t & MASK
	phase[k] = ls.phase
	attempts[k] = mini(ls.attempts, 255)
	abort[k] = ls.abort_reason
	lflags[k] = (LF_OFF if ls.assist_off else 0) | (LF_NEAR if ls.assist_near else 0)
	bearing[k] = ls.bearing
	mark[k] = ls.mark
	ga_dir[k] = ls.ga_dir
	integ[k] = Vector3(ls.integ.x, ls.integ.y, 0.0)
	pad[k] = pad_id


## The landing record after tick `t` into `ls`; returns its pad id. A tick the ring does not hold reads a fresh record.
func load_landing(t: int, ls: LandingState) -> int:
	if not has(t):
		ls.reset()
		return 0
	var k: int = t & MASK
	ls.phase = phase[k]
	ls.attempts = attempts[k]
	ls.abort_reason = abort[k]
	ls.bearing = bearing[k]
	ls.mark = mark[k]
	ls.ga_dir = ga_dir[k]
	var iv: Vector3 = integ[k]
	ls.integ = Vector2(iv.x, iv.y)
	ls.assist_off = (lflags[k] & LF_OFF) != 0
	ls.assist_near = (lflags[k] & LF_NEAR) != 0
	return pad[k]


## Clears the ring and files POSSESS_ACK `a` as the state of tick `a.tick` (rates zero, BOOST and FLIP ready as far as
## the client knows; the pilot block corrects them) with landing record `ls` (fresh, A-186.4). `st` is scratch.
func seed(a: PossessAck, d: ShipDef, ls: LandingState, st: ShipState) -> void:
	clear()
	st.p = a.p
	st.v = a.v
	var b: Basis = Basis(a.rot.normalized())
	st.fwd = -b.z
	st.up = b.y
	st.rates = Vector3.ZERO
	st.boost_time = -d.boost_cooldown_s
	st.flip_time = -d.flip_cooldown_s
	save_ship(a.tick, st)
	save_landing(a.tick, ls, 0)
