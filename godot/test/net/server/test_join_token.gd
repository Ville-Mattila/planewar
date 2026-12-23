extends GdUnitTestSuite
## NET-27 contract (server/token/MODULE.md; 04 s11.1): JoinToken, JoinKeys and JoinTokenVerifier against the vectors the
## TypeScript twin is held to (`fixtures/join_token_vectors.json`, TEST KEYS ONLY).


static func _n(d: Dictionary, key: String) -> int:
	var v: int = d[key]
	return v


func test_encode_reproduces_every_vector_byte_for_byte() -> void:
	var d: Dictionary = JoinTokenKit.doc()
	for row: Dictionary in d["tokens"]:
		var t: JoinToken = JoinTokenKit.token_of(row["claims"])
		var b: PackedByteArray = t.encode(JoinTokenKit.key(d, row["key"]))
		assert_int(b.size()).is_equal(JoinToken.BYTES)
		assert_str(b.hex_encode()).override_failure_message(row["name"]).is_equal(row["hex"])


func test_decode_reads_the_fields_back() -> void:
	var d: Dictionary = JoinTokenKit.doc()
	for row: Dictionary in d["tokens"]:
		var c: Dictionary = row["claims"]
		var t: JoinToken = JoinToken.decode(String(row["hex"]).hex_decode())
		assert_array([t.role, t.slot, t.team, t.input_class, t.flags, t.issued_at, t.expires_at]) \
				.is_equal([_n(c, "role"), _n(c, "slot"), _n(c, "team"), _n(c, "input_class"), _n(c, "flags"),
				_n(c, "issued_at"), _n(c, "expires_at")])
		assert_str(t.display_name).is_equal(c["display_name_decoded"])
		assert_array(t.user_id).is_equal(JoinToken.uuid_bytes(c["user_id"]))


func test_verifier_gives_the_expected_result_for_every_case_in_order() -> void:
	var d: Dictionary = JoinTokenKit.doc()
	var v: JoinTokenVerifier = JoinTokenKit.verifier(d)
	for c: Dictionary in d["cases"]:
		var r: JoinTokenVerifier.Outcome = v.check(JoinTokenKit.bytes(d, c["token"]), _n(c, "now"))
		assert_str(JoinTokenVerifier.Outcome.find_key(r)).override_failure_message(c["name"]).is_equal(c["result"])
		assert_bool(v.claims != null).is_equal(r == JoinTokenVerifier.Outcome.OK)
		if v.claims != null and c["commit"]:
			_burn(v, v.claims)                 # seated, then LOADED (J4)


static func _burn(v: JoinTokenVerifier, t: JoinToken) -> void:
	v.commit(t)
	if t.slot == JoinToken.SPECTATOR_SLOT:
		v.burn(t.nonce)
	else:
		v.confirm(t.slot)


func test_a_committed_nonce_stays_usable_until_it_is_confirmed_or_burnt() -> void:
	var d: Dictionary = JoinTokenKit.doc()
	var v: JoinTokenVerifier = JoinTokenKit.verifier(d)
	var player: PackedByteArray = JoinTokenKit.bytes(d, "player")
	var spectator: PackedByteArray = JoinTokenKit.bytes(d, "spectator")
	var at: int = _n(d, "issued_at") + 10
	assert_int(v.check(player, at)).is_equal(JoinTokenVerifier.Outcome.OK)
	v.commit(v.claims)
	assert_int(v.check(player, at)).is_equal(JoinTokenVerifier.Outcome.OK)        # pending: the same seat may be taken again
	assert_int(v.check(JoinTokenKit.bytes(d, "slot_thief"), at)).is_equal(JoinTokenVerifier.Outcome.SLOT_TAKEN)
	assert_int(v.check(spectator, at)).is_equal(JoinTokenVerifier.Outcome.OK)
	var spectator_nonce: PackedByteArray = v.claims.nonce
	v.commit(v.claims)
	v.confirm(JoinToken.SPECTATOR_SLOT)                                           # a spectator has no seat to confirm
	v.confirm(3)
	assert_int(v.check(player, at)).is_equal(JoinTokenVerifier.Outcome.OK)
	assert_int(v.check(spectator, at)).is_equal(JoinTokenVerifier.Outcome.OK)
	v.confirm(2)
	assert_int(v.check(player, at)).is_equal(JoinTokenVerifier.Outcome.REPLAYED)
	assert_int(v.check(spectator, at)).is_equal(JoinTokenVerifier.Outcome.OK)
	v.burn(spectator_nonce)
	assert_int(v.check(spectator, at)).is_equal(JoinTokenVerifier.Outcome.REPLAYED)
	v.check(player, at)
	v.burn(PackedByteArray())                                                     # no nonce, no change


func test_confirm_burns_every_pending_nonce_of_the_slot_and_a_burnt_one_stays_burnt() -> void:
	var d: Dictionary = JoinTokenKit.doc()
	var v: JoinTokenVerifier = JoinTokenKit.verifier(d)
	var at: int = _n(d, "issued_at") + 10
	var list: Array[JoinToken] = []
	for name: String in ["player", "same_user_again"]:
		assert_int(v.check(JoinTokenKit.bytes(d, name), at)).is_equal(JoinTokenVerifier.Outcome.OK)
		list.append(v.claims)
		v.commit(v.claims)
	v.confirm(list[0].slot)
	for name: String in ["player", "same_user_again"]:
		assert_int(v.check(JoinTokenKit.bytes(d, name), at)).is_equal(JoinTokenVerifier.Outcome.REPLAYED)
	v.commit(list[0])
	assert_int(v.check(JoinTokenKit.bytes(d, "player"), at)).is_equal(JoinTokenVerifier.Outcome.REPLAYED)


func test_refuse_reasons() -> void:
	var expected: Dictionary = {
		JoinTokenVerifier.Outcome.MALFORMED: Protocol.RefuseReason.TOKEN_INVALID,
		JoinTokenVerifier.Outcome.BAD_SIGNATURE: Protocol.RefuseReason.TOKEN_INVALID,
		JoinTokenVerifier.Outcome.EXPIRED: Protocol.RefuseReason.TOKEN_EXPIRED,
		JoinTokenVerifier.Outcome.FOREIGN_MATCH: Protocol.RefuseReason.TOKEN_INVALID,
		JoinTokenVerifier.Outcome.CONTENT_MISMATCH: Protocol.RefuseReason.CONTENT_HASH,
		JoinTokenVerifier.Outcome.SLOT_TAKEN: Protocol.RefuseReason.MATCH_FULL,
		JoinTokenVerifier.Outcome.REPLAYED: Protocol.RefuseReason.TOKEN_INVALID,
		JoinTokenVerifier.Outcome.BAD_LIFETIME: Protocol.RefuseReason.TOKEN_INVALID,
		JoinTokenVerifier.Outcome.NOT_YET_VALID: Protocol.RefuseReason.TOKEN_INVALID,
	}
	for r: JoinTokenVerifier.Outcome in expected:
		assert_int(JoinTokenVerifier.refuse_reason(r)).is_equal(expected[r])


func test_tampering_lengths_version_and_rotation() -> void:
	var d: Dictionary = JoinTokenKit.doc()
	var v: JoinTokenVerifier = JoinTokenKit.verifier(d)
	var now: int = d["issued_at"]
	var raw: PackedByteArray = JoinTokenKit.bytes(d, "player")
	for i: int in [1, 2, 20, 79, 80, 111]:
		var b: PackedByteArray = raw.duplicate()
		b[i] ^= 1
		assert_int(v.check(b, now)).is_equal(JoinTokenVerifier.Outcome.BAD_SIGNATURE)
	var lobby: PackedByteArray = raw.duplicate()
	lobby[0] = 2
	for b: PackedByteArray in [PackedByteArray(), raw.slice(0, 111), lobby]:
		assert_int(v.check(b, now)).is_equal(JoinTokenVerifier.Outcome.MALFORMED)
	var rotated: JoinTokenVerifier = JoinTokenVerifier.new(JoinKeys.parse(d["keys"]["current"], ""), v.match_id)
	assert_int(rotated.check(JoinTokenKit.bytes(d, "previous_key"), now)).is_equal(JoinTokenVerifier.Outcome.BAD_SIGNATURE)
	assert_int(rotated.check(raw, now)).is_equal(JoinTokenVerifier.Outcome.OK)


## Only a faulty signer writes these: the MAC is good, the lifetime is not 90 s.
func test_a_wrong_lifetime_is_refused_and_never_signed() -> void:
	var d: Dictionary = JoinTokenKit.doc()
	var v: JoinTokenVerifier = JoinTokenKit.verifier(d)
	var now: int = _n(d, "issued_at")
	var key: PackedByteArray = JoinTokenKit.key(d, "current")
	for expires: int in [now + 89, now + 91, JoinToken.U32_MAX]:
		var body: PackedByteArray = JoinTokenKit.bytes(d, "player").slice(0, JoinToken.BODY_BYTES)
		body.encode_u32(12, expires)
		body.append_array(JoinToken.mac(key, body))
		assert_int(v.check(body, now)).is_equal(JoinTokenVerifier.Outcome.BAD_LIFETIME)
		var t: JoinToken = JoinTokenKit.token_of(d["tokens"][0]["claims"])
		t.expires_at = expires
		assert_int(t.encode(key).size()).is_equal(0)


func test_keys_from_hex_fail_closed_without_echoing_the_value() -> void:
	var good: String = "ab".repeat(32)
	assert_bool(JoinKeys.parse(good, "").ok()).is_true()
	assert_int(JoinKeys.parse(good, "").previous.size()).is_equal(0)
	for bad: Array in [["", ""], ["ab".repeat(31), ""], ["zz".repeat(32), ""], [good + "a", ""], [good, "zz".repeat(32)]]:
		var k: JoinKeys = JoinKeys.parse(bad[0], bad[1])
		assert_bool(k.ok()).is_false()
		assert_int(k.current.size()).is_equal(0)
		assert_bool(k.error.contains("zz")).is_false()
	assert_str(JoinKeys.parse(good, "zz".repeat(32)).error).contains(JoinKeys.ENV_PREVIOUS)


func test_keys_from_env() -> void:
	var good: String = "cd".repeat(32)
	OS.set_environment(JoinKeys.ENV_CURRENT, good)
	OS.set_environment(JoinKeys.ENV_PREVIOUS, "ef".repeat(32))
	var k: JoinKeys = JoinKeys.from_env()
	OS.unset_environment(JoinKeys.ENV_CURRENT)
	OS.unset_environment(JoinKeys.ENV_PREVIOUS)
	assert_bool(k.ok()).is_true()
	assert_str(k.current.hex_encode()).is_equal(good)
	assert_int(k.previous.size()).is_equal(32)
	assert_bool(JoinKeys.from_env().ok()).is_false()


func test_an_empty_or_unready_key_set_verifies_nothing() -> void:
	var d: Dictionary = JoinTokenKit.doc()
	var v: JoinTokenVerifier = JoinTokenVerifier.new(JoinKeys.parse("", ""), JoinToken.uuid_bytes(d["match_id"]))
	assert_int(v.check(JoinTokenKit.bytes(d, "player"), _n(d, "issued_at"))).is_equal(JoinTokenVerifier.Outcome.BAD_SIGNATURE)


func test_encode_refuses_bad_fields_and_short_keys() -> void:
	var d: Dictionary = JoinTokenKit.doc()
	var t: JoinToken = JoinTokenKit.token_of(d["tokens"][0]["claims"])
	var key: PackedByteArray = JoinTokenKit.key(d, "current")
	assert_int(t.encode(key.slice(0, 31)).size()).is_equal(0)
	t.slot = 8
	assert_int(t.encode(key).size()).is_equal(0)
	assert_int(JoinToken.uuid_bytes("not-a-uuid").size()).is_equal(0)


func test_the_verifier_clock_is_injectable() -> void:
	var v: JoinTokenVerifier = JoinTokenKit.verifier(JoinTokenKit.doc())
	assert_int(v.now_s()).is_greater(1700000000)
	v.unix_time = func() -> int: return 42
	assert_int(v.now_s()).is_equal(42)
