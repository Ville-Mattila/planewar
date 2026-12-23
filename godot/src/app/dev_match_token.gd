class_name DevMatchToken extends RefCounted
## APP-02 (dev only, excluded from every export preset with `dev_match*.gd`): the 04 s11.1 JoinToken a developer's
## client signs with the local dev keys of `PW_JOIN_KEY_CURRENT` for the dev server of `dev_match_server.gd`. The match
## id is a fixed public value, not a secret. Neither key nor token is ever logged.

const MATCH_ID: String = "00000000-0000-4000-8000-0000000000de"


static func match_id() -> PackedByteArray:
	return JoinToken.uuid_bytes(MATCH_ID)


## Signed bytes for player `slot` on `team`; empty when the keys are not usable (`keys.error` names the variable).
static func sign(keys: JoinKeys, slot: int, team: int, content_hash: PackedByteArray, now_s: int) -> PackedByteArray:
	if not keys.ok():
		return PackedByteArray()
	var crypto: Crypto = Crypto.new()
	var t: JoinToken = JoinToken.new()
	t.role = Protocol.Role.PLAYER
	t.slot = slot
	t.team = team
	t.input_class = Protocol.WireInputClass.POINTER
	t.content_hash16 = content_hash.slice(0, JoinToken.HASH16_BYTES)
	t.issued_at = now_s
	t.expires_at = now_s + JoinToken.LIFETIME_S
	t.match_id = match_id()
	t.user_id = crypto.generate_random_bytes(JoinToken.FIELD_BYTES)
	t.nonce = crypto.generate_random_bytes(JoinToken.FIELD_BYTES)
	t.display_name = "dev%d" % slot
	return t.encode(keys.current)
