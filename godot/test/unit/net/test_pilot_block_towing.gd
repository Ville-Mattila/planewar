extends GdUnitTestSuite
## NET-65 (R0 A-178): pilot block byte 11 = DockState in bits 0-1, TOWING in bit 7, bits 2-6 zero; the decoder masks 0x03.
## Round trip of all four DockState values x towing, the block stays 15 B, the 04 s3.5 fixture bytes are unchanged.


func test_all_dock_states_times_towing_round_trip() -> void:
	for ds: int in 4:
		for tow: bool in [false, true]:
			var p: PilotBlock = PilotBlock.new()
			p.dock_state = ds
			p.towing = tow
			var bytes: PackedByteArray = p.to_bytes()
			assert_int(bytes.size()).is_equal(15)
			assert_int(bytes[11]).is_equal(ds | (0x80 if tow else 0))
			var q: PilotBlock = PilotBlock.new()
			assert_bool(q.read(bytes, 0)).is_true()
			assert_int(q.dock_state).is_equal(ds)
			assert_bool(q.towing).is_equal(tow)


func test_decoder_masks_dock_state_and_ignores_reserved_bits() -> void:
	var bytes: PackedByteArray = PilotBlock.new().to_bytes()
	for v: int in 256:
		bytes[11] = v
		var q: PilotBlock = PilotBlock.new()
		assert_bool(q.read(bytes, 0)).is_true()
		assert_int(q.dock_state).is_equal(v & 0x03)
		assert_bool(q.towing).is_equal((v & 0x80) != 0)
	var p: PilotBlock = PilotBlock.new()
	p.dock_state = 0xFF                                     # an out-of-range value never leaks into bit 7 or bits 2-6
	assert_int(p.to_bytes()[11]).is_equal(0x03)


func test_fixture_block_is_byte_identical_with_towing_clear() -> void:
	var p: PilotBlock = PilotBlock.new()
	p.fuel_ds = 2228
	p.ammo = 382
	p.bombs = 2
	p.hull = 100
	assert_array(p.to_bytes()).is_equal(PackedByteArray([0xB4, 0x08, 0x7E, 0x01, 2, 0, 0x64, 0, 0, 0, 0, 0, 0, 0, 0]))

