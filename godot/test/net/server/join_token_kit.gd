class_name JoinTokenKit extends RefCounted
## Test helper (NET-27): the shared cross-language vectors (TEST KEYS ONLY) and builders over them.

const PATH: String = "res://test/net/server/fixtures/join_token_vectors.json"


static func doc() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(PATH))


static func row(d: Dictionary, name: String) -> Dictionary:
	for t: Dictionary in d["tokens"]:
		if t["name"] == name:
			return t
	return {}


static func bytes(d: Dictionary, name: String) -> PackedByteArray:
	return String(row(d, name)["hex"]).hex_decode()


static func keys(d: Dictionary) -> JoinKeys:
	return JoinKeys.parse(d["keys"]["current"], d["keys"]["previous"])


static func key(d: Dictionary, which: String) -> PackedByteArray:
	return String(d["keys"][which]).hex_decode()


static func token_of(c: Dictionary) -> JoinToken:
	var t: JoinToken = JoinToken.new()
	t.role = c["role"]
	t.slot = c["slot"]
	t.team = c["team"]
	t.input_class = c["input_class"]
	t.flags = c["flags"]
	t.content_hash16 = String(c["content_hash16"]).hex_decode()
	t.issued_at = c["issued_at"]
	t.expires_at = c["expires_at"]
	t.match_id = JoinToken.uuid_bytes(c["match_id"])
	t.user_id = JoinToken.uuid_bytes(c["user_id"])
	t.nonce = String(c["nonce"]).hex_decode()
	t.display_name = c["display_name"]
	return t


static func verifier(d: Dictionary) -> JoinTokenVerifier:
	return JoinTokenVerifier.new(keys(d), JoinToken.uuid_bytes(d["match_id"]), String(d["content_hash"]).hex_decode())
