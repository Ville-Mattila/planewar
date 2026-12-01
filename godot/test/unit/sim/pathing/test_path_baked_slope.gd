extends GdUnitTestSuite
## TA-54 (R0 B.11 A-55, 03 s8.3): `face<f>.pslope.u8`, the per-path-cell max slope the baker writes, replaces the lazy
## `Terrain.slope_deg_at` sampling in `Pathing.prepare`. Baked and sampled paths give the same slope bytes and the
## same region graphs on the three v1 maps; a corrupt or absent file behaves as the contract says.

const MAPS: PackedStringArray = ["res://content/maps/tiny_test", "res://content/maps/s_world1_r6000", "res://content/maps/cradle"]
const MASKS: Array[float] = [25.0, 20.0]       # Harvester / Siege Crawler max_slope_deg (defs)
const TMP: String = "user://ta54_map"


func _baked(dir: String) -> Pathing:
	var t: Terrain = Terrain.new()
	assert_int(t.load_map(dir)).is_equal(OK)
	var p: Pathing = Pathing.new(120)
	assert_int(p.load_weights(dir)).is_equal(OK)
	p.set_terrain(t)
	return p


func _sampled(dir: String, weights: PackedByteArray) -> Pathing:
	var t: Terrain = Terrain.new()
	assert_int(t.load_map(dir)).is_equal(OK)
	var p: Pathing = Pathing.new(120)
	assert_bool(p.set_weights(weights)).is_true()
	p.set_terrain(t)
	return p


func _state(p: Pathing) -> PackedByteArray:
	var buf: StreamPeerBuffer = StreamPeerBuffer.new()
	p.clusters.write_state(buf)
	return buf.data_array


func test_baked_slopes_are_installed_and_hash_checked_on_the_three_maps() -> void:
	for dir: String in MAPS:
		var p: Pathing = _baked(dir)
		assert_str(p.grid.baked_slope_hash).is_not_empty()
		assert_int(p.grid.slope_q.size()).is_equal(PathGrid.CELLS)
		assert_int(p.grid.slope_q.count(PathGrid.SLOPE_UNKNOWN)).is_equal(0)   # nothing is left to sample
		assert_bool(p.grid.slopes_custom).is_false()                           # S4 does not carry them


func test_baked_equals_sampled_slope_and_region_graphs_on_the_three_maps() -> void:
	for dir: String in MAPS:
		var a: Pathing = _baked(dir)
		var b: Pathing = _sampled(dir, a.grid.weights)
		for c: int in PathGrid.CELLS:
			if a.grid.slope_q[c] != b.grid.sample_slope(c):
				fail("%s cell %d: baked %d, sampled %d" % [dir, c, a.grid.slope_q[c], b.grid.slope_q[c]])
				return
		for deg: float in MASKS:
			a.prepare(Pathing.mask_for(deg))
			b.prepare(Pathing.mask_for(deg))
		assert_int(a.clusters.builds).is_equal(b.clusters.builds)
		assert_int(a.clusters.orphans).is_equal(b.clusters.orphans)
		assert_int(a.clusters.overflows).is_equal(b.clusters.overflows)
		assert_bool(_state(a) == _state(b)).is_true()        # adjacency, centres and weights of every region, both masks
		assert_int(a.grid.slope_q.count(PathGrid.SLOPE_UNKNOWN)).is_equal(0)   # prepare sampled no texel (R0 A-173)
		assert_bool(a.grid.slopes_custom).is_false()
		assert_str(a.grid.baked_slope_hash).is_not_empty()


# Reports the baked and the sampled prepare of both masks on cradle through PerfGate (R0 A-173, TA-54): the bound is
# the sampled time measured here, so no number is invented; the check is hard only on the pinned runner (R0 B.17 A-97).
# The structural claim (no texel sampled) is the SLOPE_UNKNOWN count asserted above.
func test_prepare_of_both_masks_baked_versus_sampled_on_cradle() -> void:
	var dir: String = "res://content/maps/cradle"
	var baked_us: float = _prepare_both(_baked(dir)) * 1000000.0
	var sampled_us: float = _prepare_both(_sampled(dir, _baked(dir).grid.weights)) * 1000000.0
	print("TA54_PREPARE cradle baked_s=%.3f sampled_s=%.3f" % [baked_us / 1000000.0, sampled_us / 1000000.0])
	assert_bool(PerfGate.check("pathing.prepare_baked_cradle", baked_us, sampled_us, "R0 A-173 (TA-54): baked prepare < sampled prepare")) \
		.override_failure_message("baked prepare %.0f us is not below sampled %.0f us" % [baked_us, sampled_us]).is_true()


func _prepare_both(p: Pathing) -> float:
	var t0: int = Time.get_ticks_usec()
	for deg: float in MASKS:
		p.prepare(Pathing.mask_for(deg))
	return float(Time.get_ticks_usec() - t0) / 1000000.0


func test_a_corrupt_baked_slope_file_fails_the_load() -> void:
	_copy_map("res://content/maps/tiny_test", false)
	var f: FileAccess = FileAccess.open(TMP.path_join("face3.pslope.u8"), FileAccess.READ_WRITE)
	f.seek(100)
	var b: int = f.get_8()
	f.seek(100)
	f.store_8(b ^ 1)
	f.close()
	var p: Pathing = Pathing.new(120)
	assert_int(p.load_weights(TMP)).is_equal(ERR_FILE_CORRUPT)


func test_a_map_without_baked_slopes_still_samples_lazily() -> void:
	_copy_map("res://content/maps/tiny_test", true)
	var t: Terrain = Terrain.new()
	var p: Pathing = Pathing.new(120)
	assert_int(p.load_weights(TMP)).is_equal(OK)
	assert_str(p.grid.baked_slope_hash).is_empty()
	assert_int(p.grid.slope_q.count(PathGrid.SLOPE_UNKNOWN)).is_equal(PathGrid.CELLS)
	assert_int(t.load_map("res://content/maps/tiny_test")).is_equal(OK)
	p.set_terrain(t)
	var _s: int = p.grid.sample_slope(1234)
	assert_int(p.grid.slope_q[1234]).is_not_equal(PathGrid.SLOPE_UNKNOWN)


func test_another_maps_terrain_drops_the_baked_slopes() -> void:
	var p: Pathing = _baked("res://content/maps/cradle")
	var other: Terrain = Terrain.new()
	assert_int(other.load_map("res://content/maps/tiny_test")).is_equal(OK)
	p.set_terrain(other)
	assert_str(p.grid.baked_slope_hash).is_empty()
	assert_int(p.grid.slope_q.count(PathGrid.SLOPE_UNKNOWN)).is_equal(PathGrid.CELLS)


func test_read_slope_faces_returns_all_cells_or_empty() -> void:
	for dir: String in MAPS:
		assert_int(PathGrid.read_slope_faces(dir).size()).is_equal(PathGrid.CELLS)
	_copy_map("res://content/maps/tiny_test", true)
	assert_bool(PathGrid.read_slope_faces(TMP).is_empty()).is_true()          # stripped: not listed
	_copy_map("res://content/maps/tiny_test", false)
	var f: FileAccess = FileAccess.open(TMP.path_join("face0.pslope.u8"), FileAccess.READ_WRITE)
	f.seek(7)
	var b: int = f.get_8()
	f.seek(7)
	f.store_8(b ^ 1)
	f.close()
	assert_bool(PathGrid.read_slope_faces(TMP).is_empty()).is_true()          # corrupt: hash differs


func test_override_slope_then_set_terrain_clears_the_baked_hash() -> void:
	var dir: String = "res://content/maps/tiny_test"
	var p: Pathing = _baked(dir)
	p.override_slope(500, 3)
	assert_str(p.grid.baked_slope_hash).is_empty()
	var t: Terrain = Terrain.new()
	assert_int(t.load_map(dir)).is_equal(OK)
	p.set_terrain(t)
	assert_str(p.grid.baked_slope_hash).is_empty()
	assert_int(p.grid.slope_q.count(PathGrid.SLOPE_UNKNOWN)).is_equal(PathGrid.CELLS)   # the override is gone, lazy again


func test_read_state_with_custom_slopes_clears_the_baked_hash() -> void:
	var dir: String = "res://content/maps/tiny_test"
	var a: Pathing = _baked(dir)
	a.override_slope(500, 3)
	var buf: StreamPeerBuffer = StreamPeerBuffer.new()
	a.write_state(buf)
	var b: Pathing = _baked(dir)
	assert_str(b.grid.baked_slope_hash).is_not_empty()
	var rd: StreamPeerBuffer = StreamPeerBuffer.new()
	rd.data_array = buf.data_array
	assert_bool(b.read_state(rd)).is_true()
	assert_str(b.grid.baked_slope_hash).is_empty()


func test_load_weights_installs_only_for_a_matching_terrain() -> void:
	var tiny: String = "res://content/maps/tiny_test"
	var other: Terrain = Terrain.new()
	assert_int(other.load_map("res://content/maps/cradle")).is_equal(OK)
	var p: Pathing = Pathing.new(120)
	p.set_terrain(other)
	assert_int(p.load_weights(tiny)).is_equal(OK)
	assert_str(p.grid.baked_slope_hash).is_empty()
	assert_int(p.grid.slope_q.count(PathGrid.SLOPE_UNKNOWN)).is_equal(PathGrid.CELLS)
	var same: Terrain = Terrain.new()
	assert_int(same.load_map(tiny)).is_equal(OK)
	var q: Pathing = Pathing.new(120)
	q.set_terrain(same)
	assert_int(q.load_weights(tiny)).is_equal(OK)
	assert_str(q.grid.baked_slope_hash).is_not_empty()
	assert_int(q.grid.slope_q.count(PathGrid.SLOPE_UNKNOWN)).is_equal(0)


# Copies tiny_test's path and pslope faces plus meta.json to user://; `strip` removes the pslope entries from meta.
func _copy_map(src: String, strip: bool) -> void:
	var _d: Error = DirAccess.make_dir_recursive_absolute(TMP)
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(src.path_join("meta.json")))
	var outputs: Dictionary = meta["outputs"]
	for key: String in outputs.keys():
		if strip and key.ends_with(".pslope.u8"):
			var _e: bool = outputs.erase(key)
	var m: FileAccess = FileAccess.open(TMP.path_join("meta.json"), FileAccess.WRITE)
	m.store_string(JSON.stringify(meta))
	m.close()
	for face: int in 6:
		for kind: String in ["path", "pslope"]:
			var name: String = "face%d.%s.u8" % [face, kind]
			var o: FileAccess = FileAccess.open(TMP.path_join(name), FileAccess.WRITE)
			o.store_buffer(FileAccess.get_file_as_bytes(src.path_join(name)))
			o.close()
