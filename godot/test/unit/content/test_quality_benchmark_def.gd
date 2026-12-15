extends GdUnitTestSuite
## TA-31: quality_tiers.json `benchmark` block loads into ContentSet.quality_benchmark (06 s9.3, 03 s13).


func test_block_loads_with_the_documented_values() -> void:
	var b: QualityBenchmarkDef = Ai16Kit.content().quality_benchmark
	assert_float(b.duration_s).is_equal(2.0)
	assert_int(b.chunk_count).is_equal(20)
	assert_int(b.chunk_depth).is_equal(5)
	assert_int(b.icon_count).is_equal(400)
	assert_int(b.warmup_frames).is_equal(3)
	assert_float(b.p90_high_ms).is_equal(12.0)
	assert_float(b.p90_medium_ms).is_equal(22.0)
	assert_float(b.p90_high_phone_ms).is_equal(10.0)
	assert_int(b.min_cores_high).is_equal(4)
	assert_float(b.downshift_window_s).is_equal(10.0)
	assert_float(b.downshift_over_factor).is_equal(1.25)
	assert_float(b.downshift_sustain_s).is_equal(20.0)
	assert_int(b.errors.size()).is_equal(0)


func test_from_dict_reads_overrides_and_the_deck_row_is_in_medium() -> void:
	var b: QualityBenchmarkDef = QualityBenchmarkDef.from_dict({"duration_s": 1.5, "downshift": {"sustain_s": 7.0}})
	assert_float(b.duration_s).is_equal(1.5)
	assert_float(b.downshift_sustain_s).is_equal(7.0)
	assert_float(b.p90_high_ms).is_equal(12.0)
	for t: QualityTierDef in Ai16Kit.content().quality_tiers:
		if t.id == &"medium":
			assert_float(Def.num(t.raw.get("scaling_3d_scale_deck"))).is_equal(1.0)
			assert_int(roundi(Def.num(t.raw.get("deck_native_height_px")))).is_equal(800)


func _fields(b: QualityBenchmarkDef) -> Array:
	return [b.duration_s, b.chunk_count, b.chunk_depth, b.icon_count, b.builds_per_frame, b.warmup_frames, b.p90_high_ms,
		b.p90_medium_ms, b.p90_high_phone_ms, b.min_cores_high, b.downshift_window_s, b.downshift_over_factor, b.downshift_sustain_s]


## R0 A-190: the block is optional; the code defaults are pinned to the shipped file so the two cannot drift.
func test_absent_block_keeps_defaults_equal_to_the_shipped_file() -> void:
	var shipped: Array = _fields(Ai16Kit.content().quality_benchmark)
	assert_array(_fields(QualityBenchmarkDef.new())).is_equal(shipped)
	assert_array(_fields(QualityBenchmarkDef.from_dict({}))).is_equal(shipped)
	var texts: Dictionary = {}
	for f: String in DirAccess.get_files_at(FlightTestKit.REAL_DEFS_DIR):
		if f.ends_with(".json"):
			texts[f] = FileAccess.get_file_as_string(FlightTestKit.REAL_DEFS_DIR + f)
	var parsed: Variant = JSON.parse_string(str(texts["quality_tiers.json"]))
	var top: Dictionary = parsed
	assert_bool(top.erase("benchmark")).is_true()
	texts["quality_tiers.json"] = JSON.stringify(top)
	var set: ContentSet = ContentLoader.build(texts, {})
	assert_array(set.errors).is_empty()
	assert_bool(set.ok()).is_true()
	assert_array(_fields(set.quality_benchmark)).is_equal(shipped)
	assert_int(set.quality_tiers.size()).is_equal(3)
