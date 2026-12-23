class_name JoinTokenVerifier extends RefCounted
## The HELLO token checks of one match process (04 s11.1; NET-27), in the doc's order: length and version, HMAC under
## CURRENT then PREVIOUS, lifetime (exactly 90 s), issued in the future, expiry (both +-30 s skew), match id, content_hash16, slot claimed by another user, nonce replay.
## `check` changes no ledger; the session calls `commit` once the player is actually seated, so a HELLO refused for another
## reason (match full) does not burn the token.

enum Outcome { OK, MALFORMED, BAD_SIGNATURE, EXPIRED, FOREIGN_MATCH, CONTENT_MISMATCH, SLOT_TAKEN, REPLAYED,
		BAD_LIFETIME, NOT_YET_VALID }

var keys: JoinKeys
var match_id: PackedByteArray
var content_hash: PackedByteArray           ## empty = content_hash16 not checked
var unix_time: Callable = Callable()        ## () -> int unix seconds; unset = the system clock
var claims: JoinToken = null                ## the fields of the latest OK check, else null

var _nonces: Dictionary[PackedByteArray, bool] = {}
var _slots: Dictionary[int, PackedByteArray] = {}    ## slot -> user_id that claimed it


func _init(p_keys: JoinKeys, p_match_id: PackedByteArray, p_content_hash: PackedByteArray = PackedByteArray()) -> void:
	keys = p_keys
	match_id = p_match_id
	content_hash = p_content_hash


func now_s() -> int:
	if unix_time.is_valid():
		var at: int = unix_time.call()
		return at
	return floori(Time.get_unix_time_from_system())


func check(bytes: PackedByteArray, at_s: int) -> Outcome:
	claims = null
	if bytes.size() != JoinToken.BYTES or bytes[0] != JoinToken.VERSION:
		return Outcome.MALFORMED
	if not JoinToken.mac_matches(bytes, keys.current) and not JoinToken.mac_matches(bytes, keys.previous):
		return Outcome.BAD_SIGNATURE
	var t: JoinToken = JoinToken.decode(bytes)
	if t == null:
		return Outcome.MALFORMED
	if t.expires_at - t.issued_at != JoinToken.LIFETIME_S:
		return Outcome.BAD_LIFETIME
	if t.issued_at > at_s + JoinToken.SKEW_S:
		return Outcome.NOT_YET_VALID
	if at_s > t.expires_at + JoinToken.SKEW_S:
		return Outcome.EXPIRED
	if t.match_id != match_id:
		return Outcome.FOREIGN_MATCH
	if not content_hash.is_empty() and t.content_hash16 != content_hash.slice(0, JoinToken.HASH16_BYTES):
		return Outcome.CONTENT_MISMATCH
	if t.slot != JoinToken.SPECTATOR_SLOT and _slots.has(t.slot) and _slots[t.slot] != t.user_id:
		return Outcome.SLOT_TAKEN
	if _nonces.has(t.nonce):
		return Outcome.REPLAYED
	claims = t
	return Outcome.OK


## Burns the nonce and binds the slot to the user.
func commit(t: JoinToken) -> void:
	_nonces[t.nonce] = true
	if t.slot != JoinToken.SPECTATOR_SLOT:
		_slots[t.slot] = t.user_id


## The wire REFUSE reason of a failed check (RefuseReason has no finer values for the rest).
static func refuse_reason(r: Outcome) -> int:
	match r:
		Outcome.EXPIRED:
			return Protocol.RefuseReason.TOKEN_EXPIRED
		Outcome.SLOT_TAKEN:
			return Protocol.RefuseReason.MATCH_FULL
		Outcome.CONTENT_MISMATCH:
			return Protocol.RefuseReason.CONTENT_HASH
	return Protocol.RefuseReason.TOKEN_INVALID
