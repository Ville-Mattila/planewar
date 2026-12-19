class_name PredictCorrect extends RefCounted
## Reconciliation's comparison (04 s5.3) against what the wire actually says. The client's mirror entry for the possessed
## ship at tick t is quantised: the true position lies within POS_BAND levels per ENU axis of the dead-reckoned entry
## (a residual under one POS_SMALL step is never sent, A-39; a sent one is rounded to 4 levels), the true velocity
## rounds to the held i8 (VEL is sent whenever the quantised value changes) and the true orientation quantises to the
## held quat_s3 (ORI likewise: within ORI_TOL_RAD of its centre). A predicted state that satisfies all three is
## indistinguishable from the server's, so it is kept bit for bit and nothing is replayed; otherwise each failing part
## is moved the least distance that makes it consistent (position and velocity clamped per ENU axis into the band,
## orientation turned toward the held one until ORI_TOL_RAD).
## Static, allocation-free; the quantisers are Codec's, so both ends round identically.

const POS_BAND: int = 3                     ## SnapshotMasks.POS_SEND_MIN - 1: |round(true) - held| in levels, every axis
## The test on the unrounded predicted level: the true one lies within POS_BAND + 0.5 of the held level; 0.1 level more
## (4 mm) absorbs float32 noise of a prediction sitting on the rounding edge, which a rounded test flagged and moved
## by half a level (NET-18 round 1: the loaded-Hauler dock run, a 1 mm prediction turned into a 3 cm one). A flagged
## prediction is still clamped to POS_BAND.
const POS_EDGE: float = 3.6
const VEL_HALF: float = 0.999               ## just under Codec.VEL_UNIT / 2: inside the held i8 step
## quat_s3 cell radius: 10-bit components, step 1 / (511 sqrt 2), half a step (0.00069) on each of the three sent
## components and up to 3 x 0.00069 on the rebuilt one (all four near 0.5) -> |dq| <= 0.0024, 2 asin = 0.0048 rad;
## 0.006 adds float32 noise. A prediction inside it is as good as the held value.
const ORI_TOL_RAD: float = 0.006
const FIXED_POS: int = 1
const FIXED_VEL: int = 2
const FIXED_ORI: int = 4


## The entry's position at tick `t` (BaselineFrame.shown_levels: the dead-reckoned mirror both ends hold).
static func server_pos(f: BaselineFrame, i: int, t: int, grav: bool, g: float, dt: float) -> Vector3:
	var lv: Vector3i = f.shown_levels(i, t, grav, g, dt)
	return Codec.dequantize_pos(Codec.pack_pos(Codec.pos_cell(f.pos[i]), lv.x, lv.y, lv.z))


static func server_vel(f: BaselineFrame, i: int, t: int, grav: bool, g: float, dt: float) -> Vector3:
	var fine: int = DeadReckon.dr_fine(f.pos[i], f.vel[i], t - f.etick[i], f.base_grav(i, grav), g, dt)
	return NetPose.fine_to_world(fine, Codec.pos_cell(f.pos[i]))


## The rotation the server quantises for a ship with this fwd / up (FrameFiller's path, float32 like its cache).
static func wire_quat(fwd: Vector3, up: Vector3) -> Quaternion:
	var q: Quaternion = Basis(fwd.cross(up), up, -fwd).get_rotation_quaternion()
	var c: Vector4 = Vector4(q.x, q.y, q.z, q.w)
	return Quaternion(c.x, c.y, c.z, c.w)


## Sets `st.fwd` / `st.up` from a quat_s3 (basis x right, y up, z = -forward).
static func set_rot(st: ShipState, bits: int) -> void:
	var b: Basis = Basis(Codec.dequantize_quat(bits))
	st.fwd = -b.z
	st.up = b.y


## Moves the failing parts of `st` into the entry's quantisation band; returns FIXED_* bits (0 = consistent, untouched).
static func correct(st: ShipState, f: BaselineFrame, i: int, t: int, grav: bool, g: float, dt: float) -> int:
	var fixed: int = 0
	var cell: int = Codec.pos_cell(f.pos[i])
	var b: Basis = Codec.cell_frame(cell)
	var c: Vector3 = Codec.cell_centre(cell)
	var lv: Vector3i = f.shown_levels(i, t, grav, g, dt)
	var d: Vector3 = st.p - c
	var le: float = (d.dot(b.x) + Codec.POS_EN_HALF) / Codec.POS_EN_QUANTUM
	var ln: float = (d.dot(b.y) + Codec.POS_EN_HALF) / Codec.POS_EN_QUANTUM
	var lu: float = (d.dot(b.z) - Codec.POS_U_MIN) / Codec.POS_U_QUANTUM
	if absf(le - float(lv.x)) > POS_EDGE or absf(ln - float(lv.y)) > POS_EDGE or absf(lu - float(lv.z)) > POS_EDGE:
		le = clampf(le, float(lv.x - POS_BAND), float(lv.x + POS_BAND))      # into the band, half a level inside its edge
		ln = clampf(ln, float(lv.y - POS_BAND), float(lv.y + POS_BAND))      # (an edge clamp re-flags on the next snapshot:
		lu = clampf(lu, float(lv.z - POS_BAND), float(lv.z + POS_BAND))      # TARGET 62 -> 100 corrections)
		st.p = c + b.x * (le * Codec.POS_EN_QUANTUM - Codec.POS_EN_HALF) + b.y * (ln * Codec.POS_EN_QUANTUM - Codec.POS_EN_HALF) \
				+ b.z * (lu * Codec.POS_U_QUANTUM + Codec.POS_U_MIN)
		fixed |= FIXED_POS
	var sv: Vector3 = b.transposed() * server_vel(f, i, t, grav, g, dt)
	var pv: Vector3 = b.transposed() * st.v
	var cv: Vector3 = Vector3(_vel_axis(pv.x, sv.x), _vel_axis(pv.y, sv.y), _vel_axis(pv.z, sv.z))
	if cv != pv:
		st.v = b * cv
		fixed |= FIXED_VEL
	var bits: int = f.ori[i]
	if bits != BaselineFrame.ORI_UNKNOWN:
		var qp: Quaternion = wire_quat(st.fwd, st.up)
		var qc: Quaternion = Codec.dequantize_quat(bits)
		var ang: float = qp.angle_to(qc)
		if ang > ORI_TOL_RAD:
			var rb: Basis = Basis(qp.slerp(qc, 1.0 - ORI_TOL_RAD / ang).normalized())
			st.fwd = -rb.z
			st.up = rb.y
			fixed |= FIXED_ORI
	return fixed


# One ENU velocity axis: kept when it rounds to the held step, else clamped into it (an axis at the i8 limit is open
# on its far side: the wire clamps there).
static func _vel_axis(pred: float, held: float) -> float:
	var lim: float = float(Codec.VEL_MAX) * Codec.VEL_UNIT
	var lo: float = -INF if held <= -lim else held - VEL_HALF
	var hi: float = INF if held >= lim else held + VEL_HALF
	if pred >= lo and pred <= hi:
		return pred
	return clampf(pred, lo, hi)
