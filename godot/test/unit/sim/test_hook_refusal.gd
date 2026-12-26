extends GdUnitTestSuite
## AI-59, R0 B.41 A-198 in the sim: `SimAiHook.deserialize` answers, a hook that refuses its bytes refuses the save
## (`SimSerialize.read` null, `last_status` HOOK_REFUSED), and `last_status` tells that from every other reason.

const S := SimSerialize.Status


class Hook extends SimAiHook:
	var bytes: PackedByteArray = PackedByteArray([1, 2, 3])
	var accept: bool = true
	var got: Array[PackedByteArray] = []

	func serialize() -> PackedByteArray:
		return bytes

	func deserialize(b: PackedByteArray) -> bool:
		got.append(b)
		return accept


func test_the_base_hook_accepts() -> void:
	assert_bool(SimAiHook.new().deserialize(PackedByteArray([7]))).is_true()


func test_status_ordinals_are_appended() -> void:
	assert_int(S.CONTENT_MISMATCH).is_equal(5)
	assert_int(S.HOOK_REFUSED).is_equal(6)
	assert_int(S.CORRUPT).is_equal(7)


func test_a_refusing_hook_refuses_the_world() -> void:
	var w: SimWorld = WorldTestKit.world(59)
	w.set_ai_hook(Hook.new())
	var bytes: PackedByteArray = w.serialize()
	var h: Hook = Hook.new()
	assert_object(SimWorld.deserialize(bytes, w._defs.content, h)).is_not_null()
	assert_int(SimSerialize.last_status).is_equal(S.OK)
	assert_array(h.got).has_size(1)
	assert_array(Array(h.got[0])).is_equal([1, 2, 3])
	h.accept = false
	assert_object(SimWorld.deserialize(bytes, w._defs.content, h)).is_null()
	assert_int(SimSerialize.last_status).is_equal(S.HOOK_REFUSED)
	assert_object(SimWorld.deserialize(bytes, w._defs.content, null)).is_not_null()   # no hook: nothing to refuse
	assert_int(SimSerialize.last_status).is_equal(S.OK)


func test_last_status_names_the_other_refusals() -> void:
	var w: SimWorld = WorldTestKit.world(59)
	var c: ContentSet = w._defs.content
	var good: PackedByteArray = w.serialize()
	var h: Hook = Hook.new()
	var bad: PackedByteArray = good.duplicate()
	bad[bad.size() - 1] = bad[bad.size() - 1] ^ 0xFF
	assert_object(SimWorld.deserialize(bad, c, h)).is_null()
	assert_int(SimSerialize.last_status).is_equal(S.CORRUPT)
	var old: PackedByteArray = good.duplicate()
	old.encode_u32(4, SimSerialize.FORMAT - 1)
	assert_object(SimWorld.deserialize(old, c, h)).is_null()
	assert_int(SimSerialize.last_status).is_equal(S.OLD_FORMAT)
	assert_object(SimWorld.deserialize(good.slice(0, 5), c, h)).is_null()
	assert_int(SimSerialize.last_status).is_equal(S.TOO_SHORT)
	assert_array(h.got).is_empty()   # the hook is asked last: never for a file refused for another reason
