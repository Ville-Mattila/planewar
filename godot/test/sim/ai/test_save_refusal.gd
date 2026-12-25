extends GdUnitTestSuite
## AI-59, R0 B.41 A-198: a save whose AI bytes are cut or altered is refused as a whole. A cradle match with a Commander bot and an
## Adjutant (every section of `AiDriverCodec` non-empty): the bytes cut by 5, cut inside each section in turn (as they are,
## and behind a header made to match), with a section shortened under a correct header, and with one byte altered in each
## section, give null and HOOK_REFUSED, and the driver is left empty; wholly empty hook bytes load as a fresh state.

const S := SimSerialize.Status


## Writes `bytes` as the hook section, whatever the world's driver would write.
class Swap extends SimAiHook:
	var bytes: PackedByteArray

	func _init(b: PackedByteArray) -> void:
		bytes = b

	func serialize() -> PackedByteArray:
		return bytes


var _w: SimWorld
var _d: AiDriver
var _hook: PackedByteArray


func before() -> void:
	_w = Ai23Kit.world(59, &"cradle", true, &"vanguard", &"vanguard", true, OrderRig.content())
	_w.add_player(0, 0, &"vanguard", PlayerTable.KIND_HUMAN)
	_d = OrderRig.new_driver(_w.terrain())
	_w.set_ai_hook(_d)
	_d.schedule_bot(2, 1)
	_d.set_adjutant(0, &"adjutant_economy", true, 7)
	for _k: int in 95:
		_w.step()
		var _e: Array[SimEvent] = _w.drain_events()
	_hook = _d.serialize()


func after() -> void:
	_w = null
	_d = null


# The offset and size of every section inside the body.
func _sections(body: PackedByteArray) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var at: int = 1 + 4 + 4 + 5 * body.decode_u32(5) + Rng.STATE_BYTES
	for _k: int in AiDriverCodec.SECTIONS.size():
		var n: int = body.decode_u32(at)
		out.append(Vector2i(at + 4, n))
		at += 4 + n
	assert_int(at).is_equal(body.size())
	return out


func _load(hook: PackedByteArray, d: AiDriver) -> SimWorld:
	_w.set_ai_hook(Swap.new(hook))
	var bytes: PackedByteArray = _w.serialize()
	_w.set_ai_hook(_d)
	return SimWorld.deserialize(bytes, OrderRig.content(), d)


func _refused(hook: PackedByteArray, what: String) -> void:
	var d: AiDriver = OrderRig.new_driver(_w.terrain())
	var fresh: PackedByteArray = d.serialize()
	assert_object(_load(hook, d)).override_failure_message(what).is_null()
	assert_int(SimSerialize.last_status).override_failure_message(what).is_equal(S.HOOK_REFUSED)
	assert_bool(d.serialize() == fresh).override_failure_message(what + ": the driver keeps a part").is_true()


func test_the_whole_bytes_load() -> void:
	var d: AiDriver = OrderRig.new_driver(_w.terrain())
	assert_object(_load(_hook, d)).is_not_null()
	assert_int(SimSerialize.last_status).is_equal(S.OK)
	assert_bool(d.serialize() == _hook).is_true()
	for sec: Vector2i in _sections(_hook.slice(AiDriverCodec.HEADER_BYTES)):
		assert_int(sec.y).is_greater(0)   # each section below is a real one


func test_bytes_cut_by_five_are_refused() -> void:
	_refused(_hook.slice(0, _hook.size() - 5), "cut by 5")
	_refused(_hook.slice(0, 3), "three bytes left")
	_refused(_hook + PackedByteArray([0]), "a byte too many")


func test_bytes_cut_inside_each_section_are_refused() -> void:
	var body: PackedByteArray = _hook.slice(AiDriverCodec.HEADER_BYTES)
	var secs: Array[Vector2i] = _sections(body)
	for k: int in secs.size():
		var sec: String = AiDriverCodec.SECTIONS[k]
		var mid: int = secs[k].x + (secs[k].y >> 1)
		_refused(_hook.slice(0, AiDriverCodec.HEADER_BYTES + mid), "%s cut" % sec)
		_refused(AiDriverCodec.pack(body.slice(0, mid)), "%s cut, header made to match" % sec)
		_refused(AiDriverCodec.pack(body.slice(0, secs[k].x - 4)), "%s and what follows left out" % sec)


# The section's own reader: five bytes gone from its end, every length and the digest made to match.
func test_a_shortened_section_under_correct_lengths_is_refused() -> void:
	var body: PackedByteArray = _hook.slice(AiDriverCodec.HEADER_BYTES)
	var secs: Array[Vector2i] = _sections(body)
	for k: int in secs.size():
		var short: PackedByteArray = body.slice(0, secs[k].x + secs[k].y - 5)
		short.encode_u32(secs[k].x - 4, secs[k].y - 5)
		short.append_array(body.slice(secs[k].x + secs[k].y))
		_refused(AiDriverCodec.pack(short), "%s five bytes short" % AiDriverCodec.SECTIONS[k])


func test_an_altered_byte_is_refused() -> void:
	var secs: Array[Vector2i] = _sections(_hook.slice(AiDriverCodec.HEADER_BYTES))
	for k: int in secs.size():
		var bad: PackedByteArray = _hook.duplicate()
		var at: int = AiDriverCodec.HEADER_BYTES + secs[k].x + (secs[k].y >> 1)
		bad[at] = bad[at] ^ 1
		_refused(bad, "%s: a bit altered" % AiDriverCodec.SECTIONS[k])
	var old: PackedByteArray = _hook.duplicate()
	old[0] = AiDriverCodec.FORMAT - 1
	_refused(old, "another FORMAT")


func test_a_save_without_hook_bytes_loads_fresh() -> void:
	var d: AiDriver = OrderRig.new_driver(_w.terrain())
	var fresh: PackedByteArray = d.serialize()
	var w: SimWorld = _load(PackedByteArray(), d)
	assert_object(w).is_not_null()
	assert_int(SimSerialize.last_status).is_equal(S.OK)
	assert_bool(d.serialize() == fresh).is_true()
	w.step()   # and it runs
