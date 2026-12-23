extends GdUnitTestSuite
## NET-23: replay files are downloads, so their parsers are fuzzed like packets. NetFuzz.MUTATIONS mutated headers
## through ReplayHeader.parse; FILE_MUTATIONS mutated streams through open_raw, every frame, seek and redact_raw;
## GZIP_MUTATIONS mutated files through gunzip / open_bytes. Zero engine or script errors (FuzzLog).

const FILE_MUTATIONS: int = 20000     ## a mutation here reads a whole 1 s replay
const GZIP_MUTATIONS: int = 1000      ## each corrupt stream is one engine log line

var _log: FuzzLog
var _file: PackedByteArray
var _raw: PackedByteArray


func before_test() -> void:
	var rig: ReplayRig = ReplayRig.new()
	rig.build(Vector3i(2, 2, 2), Vector3i(2, 1, 1), 1, 5)
	rig.header.add_player(2, 1, 0, 1, 0, PackedByteArray([1]), "Åke é€")
	var _t: bool = rig.snap.roster.add(1, 1, SnapRig.DEF_SHIP, 1, 1, "Ace é€")
	rig.run(30, 30, 6, 9)
	_file = rig.file
	var ok: PackedByteArray = PackedByteArray([0])
	_raw = ReplayFormat.gunzip(_file, ok)
	_log = FuzzLog.install()


func after_test() -> void:
	_log.uninstall()


func _clean(i: int, what: String) -> bool:
	if _log.errors == 0:
		return true
	fail("%s mutation %d raised: %s" % [what, i, _log.first])
	return false


func test_fuzz_replay_header_100000() -> void:
	var h: ReplayHeader = ReplayHeader.new()
	var status: int = h.parse(_raw)
	assert_int(status).is_equal(ReplayFormat.Status.OK)
	var head: PackedByteArray = _raw.slice(0, h.length)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 2351
	var accepted: int = 0
	for i: int in NetFuzz.MUTATIONS:
		accepted += 1 if h.parse(NetFuzz.mutate(rng, head, head.size())) == ReplayFormat.Status.OK else 0
		if not _clean(i, "header"):
			return
	print("FUZZ replay_header n=%d accepted=%d" % [NetFuzz.MUTATIONS, accepted])
	assert_int(accepted).is_greater(0)


func test_fuzz_replay_stream() -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 2352
	var r: ReplayReader = ReplayReader.new(SnapRig.G, SnapRig.HZ)
	var frames: int = 0
	for i: int in FILE_MUTATIONS:
		var m: PackedByteArray = NetFuzz.mutate(rng, _raw, _raw.size())
		if r.open_raw(m) <= ReplayFormat.Status.RECOVERED:
			var guard: int = 0
			while r.next_frame() != ReplayReader.NO_FRAME and guard < 1000:
				guard += 1
				for s: int in 8:
					var _p: Vector3 = r.position_of(s)
			frames += guard
			var _ok: bool = r.seek(20)
		var _red: PackedByteArray = ReplayRedactor.redact_raw(m)
		if not _clean(i, "stream"):
			return
	print("FUZZ replay_stream n=%d frames=%d" % [FILE_MUTATIONS, frames])
	assert_int(frames).is_greater(FILE_MUTATIONS)


## A gzip stream with bytes behind its end once looped forever in gunzip (the inflater consumes nothing more).
func test_trailing_bytes_after_the_gzip_stream_do_not_stall() -> void:
	var longer: PackedByteArray = _file.duplicate()
	longer.append_array(PackedByteArray([1, 2, 3, 4]))
	var ok: PackedByteArray = PackedByteArray([1])
	assert_int(ReplayFormat.gunzip(longer, ok).size()).is_equal(_raw.size())
	assert_int(ok[0]).is_equal(0)


func test_redaction_refuses_a_chat_text_past_its_frame() -> void:
	var bad: PackedByteArray = _raw.duplicate()
	var r: ReplayReader = ReplayReader.new()
	assert_int(r.open_raw(bad)).is_equal(ReplayFormat.Status.OK)
	var at: int = r.frames_begin()
	while bad[at] != ReplayFormat.FrameType.CHAT:
		at += ReplayFormat.FRAME_HEADER_BYTES + bad.decode_u32(at + 5)
	bad.encode_u16(at + ReplayFormat.FRAME_HEADER_BYTES + 10, 0xFFFF)
	assert_array(ReplayRedactor.redact_raw(bad)).is_empty()
	assert_int(_log.errors).is_equal(0)


## A file without a footer may end in a half-written CHAT frame: redaction drops that tail instead of copying it.
func test_redacting_a_cut_file_drops_the_partial_frame() -> void:
	var cut: PackedByteArray = _raw.slice(0, _raw.size() - ReplayFormat.FOOTER_BYTES - 40)
	var r: ReplayReader = ReplayReader.new()
	assert_int(r.open_raw(cut)).is_equal(ReplayFormat.Status.RECOVERED)
	assert_int(ReplayRedactor.redact_raw(cut).size()).is_equal(r.frames_end())


func test_a_name_that_is_not_utf8_is_corrupt() -> void:
	var h: ReplayHeader = ReplayHeader.new()
	assert_int(h.parse(_raw)).is_equal(ReplayFormat.Status.OK)
	var bad: PackedByteArray = _raw.duplicate()
	bad[h.name_at[0] + 1] = 0xFF
	assert_int(ReplayHeader.new().parse(bad)).is_equal(ReplayFormat.Status.CORRUPT)
	assert_int(_log.errors).is_equal(0)


## A small compressed bomb: the inflater stops at the size limit and returns nothing; the default limit holds the longest
## legitimate replay (04 s13.1: 59 KB/s raw over modes.json hard_end_s 2,400 s).
func test_a_file_that_inflates_past_the_limit_is_refused() -> void:
	var zeros: PackedByteArray = PackedByteArray()
	var _r: int = zeros.resize(4 * 1024 * 1024)
	var bomb: PackedByteArray = ReplayFormat.gzip(zeros)
	assert_int(bomb.size()).is_less(64 * 1024)
	var ok: PackedByteArray = PackedByteArray([1])
	for limit: int in [0, 1024 * 1024, zeros.size() - 1]:
		assert_int(ReplayFormat.gunzip(bomb, ok, limit).size()).is_equal(0)
		assert_int(ok[0]).is_equal(0)
	assert_int(ReplayFormat.gunzip(bomb, ok, zeros.size()).size()).is_equal(zeros.size())
	assert_int(ok[0]).is_equal(1)
	assert_int(ReplayFormat.MAX_RAW_BYTES).is_greater_equal(59 * 1024 * 2400)


func test_fuzz_replay_gzip() -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 2353
	var r: ReplayReader = ReplayReader.new(SnapRig.G, SnapRig.HZ)
	for i: int in GZIP_MUTATIONS:
		var _s: int = r.open_bytes(NetFuzz.mutate(rng, _file, 12))
		# StreamPeerGZIP logs an engine error for a corrupt stream (handled: `ok[0]` = 0); only script errors count.
		if _log.script_errors != 0:
			fail("gzip mutation %d raised: %s" % [i, _log.first])
			return
	print("FUZZ replay_gzip n=%d" % GZIP_MUTATIONS)
