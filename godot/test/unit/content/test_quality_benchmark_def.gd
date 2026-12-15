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
