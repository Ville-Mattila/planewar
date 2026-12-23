extends GdUnitTestSuite
## NET-27: live GDScript <-> TypeScript both ways, and the server-ops node tests (CI has no node job of its own yet).
## Needs `node` >= 22.6 on PATH; skipped without it outside CI, a failure inside CI.

const FLEET: String = "res://../server-ops/fleet-manager"


static func _fleet(rel: String) -> String:
	return ProjectSettings.globalize_path(FLEET).path_join(rel).simplify_path()


static func _node_missing() -> bool:
	if not OS.get_environment("CI").is_empty():
		return false
	var out: Array = []
	if OS.execute("node", ["--version"], out) != 0:
		return true
	var v: PackedStringArray = String(out[0]).strip_edges().trim_prefix("v").split(".")
	return v.size() < 2 or v[0].to_int() < 22 or (v[0].to_int() == 22 and v[1].to_int() < 6)


func _node(args: Array) -> String:
	var out: Array = []
	var code: int = OS.execute("node", ["--experimental-strip-types", "--no-warnings"] + args, out, true)
	assert_int(code).override_failure_message(str(out)).is_equal(0)
	return String(out[0]).strip_edges()


func test_typescript_tests_pass(_do_skip := _node_missing(), _skip_reason := "no node >= 22.6") -> void:
	var _o: String = _node(["--test", _fleet("test/join_token.test.ts")])


func test_both_ways(_do_skip := _node_missing(), _skip_reason := "no node >= 22.6") -> void:
	var d: Dictionary = JoinTokenKit.doc()
	OS.set_environment(JoinKeys.ENV_CURRENT, d["keys"]["current"])
	var cli: String = _fleet("src/join_token_cli.ts")
	var claims: Dictionary = JoinTokenKit.row(d, "long_name")["claims"].duplicate()
	claims["nonce"] = Crypto.new().generate_random_bytes(16).hex_encode()

	var ts: PackedByteArray = _node([cli, "sign", _write(claims)]).hex_decode()
	var v: JoinTokenVerifier = JoinTokenKit.verifier(d)
	var issued: int = claims["issued_at"]
	assert_int(v.check(ts, issued)).is_equal(JoinTokenVerifier.Outcome.OK)

	var gd: PackedByteArray = JoinTokenKit.token_of(claims).encode(JoinTokenKit.key(d, "current"))
	var expires: int = claims["expires_at"]
	var said: String = _node([cli, "verify", gd.hex_encode(), d["match_id"], str(issued)])
	assert_str(said).starts_with("OK ")
	var late: String = _node([cli, "verify", gd.hex_encode(), d["match_id"], str(expires + 31)])
	assert_str(late).starts_with("EXPIRED")
	OS.unset_environment(JoinKeys.ENV_CURRENT)


func _write(claims: Dictionary) -> String:
	var path: String = "user://net27_claims.json"
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	var _ok: bool = f.store_string(JSON.stringify(claims))
	f.close()
	return ProjectSettings.globalize_path(path)
