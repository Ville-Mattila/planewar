class_name JoinToken extends RefCounted
## The signed match-join capability of 04 s11.1 (NET-27): little-endian, BODY_BYTES of fields then HMAC-SHA256 over them.
##   version u8 | role u8 | slot u8 | team u8 | input_class u8 | flags u8 | content_hash16 (2 bytes) | issued_at u32 |
##   expires_at u32 | match_id 16 | user_id 16 | nonce 16 | display_name 16 | hmac 32
## `content_hash16` is the first two bytes of CONTENT_HASH as they stand. The TypeScript twin is
## `server-ops/fleet-manager/src/join_token.ts`; both are held to `test/net/server/fixtures/join_token_vectors.json`.
## `decode` parses fields only and proves nothing: `JoinTokenVerifier` checks the MAC first.

const VERSION: int = 1                  ## 2 is the listen server's LobbyToken (not this class)
const BODY_BYTES: int = 80
const MAC_BYTES: int = 32
const BYTES: int = BODY_BYTES + MAC_BYTES
const FIELD_BYTES: int = 16             ## match_id, user_id, nonce, display_name
const HASH16_BYTES: int = 2
const LIFETIME_S: int = 90              ## expires_at = issued_at + 90 (the signer's rule)
const SKEW_S: int = 30                  ## allowed past expires_at
const SPECTATOR_SLOT: int = 255
const SEATS: int = 8
const U32_MAX: int = 0xFFFFFFFF

enum Flag { CHAT_ALLOWED = 1, ANALYTICS_OPT_OUT = 2, PARTY_LEADER = 4, DELAYED = 8 }

var role: int = 0                       ## Protocol.Role
var slot: int = 0                       ## 0-7, SPECTATOR_SLOT for a spectator
var team: int = 0
var input_class: int = 0                ## Protocol.WireInputClass
var flags: int = 0                      ## Flag bits
var content_hash16: PackedByteArray = PackedByteArray()
var issued_at: int = 0                  ## unix seconds
var expires_at: int = 0
var match_id: PackedByteArray = PackedByteArray()
var user_id: PackedByteArray = PackedByteArray()
var nonce: PackedByteArray = PackedByteArray()
var display_name: String = ""           ## UTF-8, cut at a code point to FIELD_BYTES


## The signed wire bytes; empty when a field is out of range, `expires_at` is not `issued_at + LIFETIME_S` or `key` is
## shorter than JoinKeys.MIN_KEY_BYTES.
func encode(key: PackedByteArray) -> PackedByteArray:
	if key.size() < JoinKeys.MIN_KEY_BYTES or not _valid():
		return PackedByteArray()
	var b: PackedByteArray = PackedByteArray([VERSION, role, slot, team, input_class, flags])
	b.append_array(content_hash16)
	var _r: int = b.resize(16)
	b.encode_u32(8, issued_at)
	b.encode_u32(12, expires_at)
	b.append_array(match_id)
	b.append_array(user_id)
	b.append_array(nonce)
	b.append_array(_name_bytes(display_name))
	b.append_array(mac(key, b))
	return b


static func decode(b: PackedByteArray) -> JoinToken:
	if b.size() != BYTES or b[0] != VERSION or b[1] >= Protocol.Role.size() or (b[2] >= SEATS and b[2] != SPECTATOR_SLOT):
		return null
	var t: JoinToken = JoinToken.new()
	t.role = b[1]
	t.slot = b[2]
	t.team = b[3]
	t.input_class = b[4]
	t.flags = b[5]
	t.content_hash16 = b.slice(6, 8)
	t.issued_at = b.decode_u32(8)
	t.expires_at = b.decode_u32(12)
	t.match_id = b.slice(16, 32)
	t.user_id = b.slice(32, 48)
	t.nonce = b.slice(48, 64)
	var label: PackedByteArray = b.slice(64, BODY_BYTES)
	var end: int = label.find(0)
	t.display_name = label.slice(0, end if end >= 0 else FIELD_BYTES).get_string_from_utf8()
	return t


static func mac(key: PackedByteArray, body: PackedByteArray) -> PackedByteArray:
	var h: HMACContext = HMACContext.new()
	if h.start(HashingContext.HASH_SHA256, key) != OK or h.update(body) != OK:
		return PackedByteArray()
	return h.finish()


## Constant-time MAC check of a whole token under one key; false for an empty key or a wrong length.
static func mac_matches(b: PackedByteArray, key: PackedByteArray) -> bool:
	if key.is_empty() or b.size() != BYTES:
		return false
	return Crypto.new().constant_time_compare(mac(key, b.slice(0, BODY_BYTES)), b.slice(BODY_BYTES))


## 16 bytes of a canonical or dashless UUID string, in the string's order; empty when `s` is not one.
static func uuid_bytes(s: String) -> PackedByteArray:
	var hex: String = s.replace("-", "")
	if hex.length() != 2 * FIELD_BYTES:
		return PackedByteArray()
	for i: int in hex.length():
		if not "0123456789abcdefABCDEF".contains(hex[i]):
			return PackedByteArray()
	return hex.hex_decode()


func _valid() -> bool:
	return role >= 0 and role < Protocol.Role.size() and (slot >= 0 and slot < SEATS or slot == SPECTATOR_SLOT) \
			and team >= 0 and team <= 0xFF and input_class >= 0 and input_class <= 0xFF and flags >= 0 and flags <= 0xFF \
			and content_hash16.size() == HASH16_BYTES and issued_at >= 0 and issued_at <= U32_MAX and expires_at >= 0 \
			and expires_at <= U32_MAX and expires_at - issued_at == LIFETIME_S and match_id.size() == FIELD_BYTES and user_id.size() == FIELD_BYTES \
			and nonce.size() == FIELD_BYTES


static func _name_bytes(s: String) -> PackedByteArray:
	var out: PackedByteArray = PackedByteArray()
	for i: int in s.length():
		var c: PackedByteArray = s[i].to_utf8_buffer()
		if out.size() + c.size() > FIELD_BYTES:
			break
		out.append_array(c)
	var from: int = out.size()
	var _r: int = out.resize(FIELD_BYTES)
	for i: int in range(from, FIELD_BYTES):
		out[i] = 0
	return out
