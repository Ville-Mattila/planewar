class_name PossessCodec extends RefCounted
## Wire codecs of the possession hand-off (04 s2.3, s5.4; NET-18): POSSESS_ACK (0x89, 60 B), RELEASED (0x8A, 13 B) and
## the client's read of COMMAND_RESULT (0x83, 5 B). Little-endian. Every decoder is total (CS1): it validates the whole
## message (id, exact length, finite floats, a unit quaternion, enum ranges), then writes; a rejected message writes
## nothing and never errors. An accepted message re-encodes to the identical bytes. NET-19 (server) sends the first two.

const ACK_BYTES: int = 60                   ## id + entity 4 + epoch 2 + tick 4 + p 12 + v 12 + quat 16 + fuel 2 + ammo 2 + 1 + 1 + hp 2 + kind 1
const RELEASED_BYTES: int = 13              ## id + entity 4 + epoch 2 + tick 4 + reason 1 + new_possessor 1
const RESULT_BYTES: int = 5                 ## id + seq 2 + code 1 + detail 1
const QUAT_NORM_TOL: float = 1e-3           ## |q|^2 within 1 +- this (f32 rounding of a unit quaternion is ~1e-7)
const SLOTS: int = 8                        ## RELEASED.new_possessor 0-7 or Protocol.SLOT_NONE


static func encode_ack(a: PossessAck) -> PackedByteArray:
	var b: PackedByteArray = PackedByteArray()
	var _r: int = b.resize(ACK_BYTES)
	b[0] = Protocol.POSSESS_ACK
	b.encode_u32(1, a.entity & 0xFFFFFFFF)
	b.encode_u16(5, a.epoch & 0xFFFF)
	b.encode_u32(7, a.tick & 0xFFFFFFFF)
	_put_vec(b, 11, a.p)
	_put_vec(b, 23, a.v)
	b.encode_float(35, a.rot.x)
	b.encode_float(39, a.rot.y)
	b.encode_float(43, a.rot.z)
	b.encode_float(47, a.rot.w)
	b.encode_u16(51, clampi(a.fuel_s, 0, 0xFFFF))
	b.encode_u16(53, clampi(a.ammo, 0, 0xFFFF))
	b[55] = clampi(a.bombs, 0, 255)
	b[56] = clampi(a.rockets, 0, 255)
	b.encode_u16(57, clampi(a.hp, 0, 0xFFFF))
	b[59] = clampi(a.saved_order_kind, 0, 255)
	return b


## False (nothing written) unless `b` is a well-formed POSSESS_ACK: exact length, entity != 0, finite floats, |rot| = 1.
static func decode_ack(b: PackedByteArray, out: PossessAck) -> bool:
	if out == null or b.size() != ACK_BYTES or b[0] != Protocol.POSSESS_ACK or b.decode_u32(1) == 0:
		return false
	for k: int in 10:
		var f: float = b.decode_float(11 + 4 * k)
		if is_nan(f) or is_inf(f):
			return false
	var q: Quaternion = Quaternion(b.decode_float(35), b.decode_float(39), b.decode_float(43), b.decode_float(47))
	if absf(q.length_squared() - 1.0) > QUAT_NORM_TOL:
		return false
	out.entity = b.decode_u32(1)
	out.epoch = b.decode_u16(5)
	out.tick = b.decode_u32(7)
	out.p = _get_vec(b, 11)
	out.v = _get_vec(b, 23)
	out.rot = q
	out.fuel_s = b.decode_u16(51)
	out.ammo = b.decode_u16(53)
	out.bombs = b[55]
	out.rockets = b[56]
	out.hp = b.decode_u16(57)
	out.saved_order_kind = b[59]
	return true


static func encode_released(entity: int, epoch: int, tick: int, reason: int, new_possessor: int) -> PackedByteArray:
	var b: PackedByteArray = PackedByteArray()
	var _r: int = b.resize(RELEASED_BYTES)
	b[0] = Protocol.RELEASED
	b.encode_u32(1, entity & 0xFFFFFFFF)
	b.encode_u16(5, epoch & 0xFFFF)
	b.encode_u32(7, tick & 0xFFFFFFFF)
	b[11] = reason & 0xFF
	b[12] = new_possessor & 0xFF
	return b


## out = [entity, epoch, tick, reason, new_possessor]; false (nothing written) on any malformation.
static func decode_released(b: PackedByteArray, out: PackedInt64Array) -> bool:
	if b.size() != RELEASED_BYTES or b[0] != Protocol.RELEASED or b.decode_u32(1) == 0:
		return false
	if b[11] >= Protocol.ReleaseReason.size() or (b[12] >= SLOTS and b[12] != Protocol.SLOT_NONE):
		return false
	var _r: int = out.resize(5)
	out[0] = b.decode_u32(1)
	out[1] = b.decode_u16(5)
	out[2] = b.decode_u32(7)
	out[3] = b[11]
	out[4] = b[12]
	return true


## COMMAND_RESULT as the server writes it (ClientLink.send_command_result). out = [seq, code, detail].
static func decode_result(b: PackedByteArray, out: PackedInt64Array) -> bool:
	if b.size() != RESULT_BYTES or b[0] != Protocol.COMMAND_RESULT or b[3] >= Protocol.ResultCode.size():
		return false
	if b[3] != Protocol.ResultCode.REJECTED_PLACEMENT and b[4] != 0:
		return false
	if b[3] == Protocol.ResultCode.REJECTED_PLACEMENT and b[4] >= Protocol.BuildReject.size():
		return false
	var _r: int = out.resize(3)
	out[0] = b.decode_u16(1)
	out[1] = b[3]
	out[2] = b[4]
	return true


static func encode_result(seq: int, code: int, detail: int) -> PackedByteArray:
	var b: PackedByteArray = PackedByteArray([Protocol.COMMAND_RESULT, 0, 0, code & 0xFF, detail & 0xFF])
	b.encode_u16(1, seq & 0xFFFF)
	return b


static func _put_vec(b: PackedByteArray, at: int, v: Vector3) -> void:
	b.encode_float(at, v.x)
	b.encode_float(at + 4, v.y)
	b.encode_float(at + 8, v.z)


static func _get_vec(b: PackedByteArray, at: int) -> Vector3:
	return Vector3(b.decode_float(at), b.decode_float(at + 4), b.decode_float(at + 8))


## True when u16 epoch `a` is older than `b` (serial-number order, so the wrap after 65,535 keeps working).
static func epoch_older(a: int, b: int) -> bool:
	var d: int = (b - a) & 0xFFFF
	return d > 0 and d < 0x8000
