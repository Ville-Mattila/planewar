extends GdUnitTestSuite
## TA-31: QualitySelector / QualityProbe: 06 s9.3 p90 rule, platform ceilings, the p90 itself.

const IDS: Array[StringName] = [&"low", &"medium", &"high"]


func _pc() -> QualityProbe:
	var p: QualityProbe = QualityProbe.new()
	p.adapter_name = "NVIDIA GeForce RTX 3060"
	p.processor_count = 12
	return p


func test_p90_nearest_rank() -> void:
	var s: PackedFloat32Array = PackedFloat32Array()
	for i: int in 10:
		s.append(float(i + 1))
	assert_float(QualitySelector.p90(s)).is_equal(9.0)
	assert_float(QualitySelector.p90(PackedFloat32Array())).is_equal(0.0)
	assert_float(QualitySelector.p90(PackedFloat32Array([4.0]))).is_equal(4.0)


func test_rule_thresholds_pc() -> void:
	assert_int(QualitySelector.rule_index(11.9, false)).is_equal(2)
	assert_int(QualitySelector.rule_index(12.0, false)).is_equal(1)
	assert_int(QualitySelector.rule_index(21.9, false)).is_equal(1)
	assert_int(QualitySelector.rule_index(22.0, false)).is_equal(0)


func test_phone_needs_below_10_ms_for_high() -> void:
	assert_int(QualitySelector.rule_index(9.9, true)).is_equal(2)
	assert_int(QualitySelector.rule_index(11.0, true)).is_equal(1)
	var p: QualityProbe = _pc()
	p.is_mobile = true
	assert_that(QualitySelector.pick(11.0, p, IDS)).is_equal(&"medium")
	assert_that(QualitySelector.pick(9.0, p, IDS)).is_equal(&"high")


func test_pc_picks_by_p90() -> void:
	assert_that(QualitySelector.pick(5.0, _pc(), IDS)).is_equal(&"high")
	assert_that(QualitySelector.pick(15.0, _pc(), IDS)).is_equal(&"medium")
	assert_that(QualitySelector.pick(40.0, _pc(), IDS)).is_equal(&"low")
	assert_that(QualitySelector.pick(INF, _pc(), IDS)).is_equal(&"low")


func test_platform_ceilings() -> void:
	var deck: QualityProbe = _pc()
	deck.is_deck = true
	assert_that(QualitySelector.pick(2.0, deck, IDS)).is_equal(&"medium")
	var web: QualityProbe = _pc()
	web.is_web = true
	assert_that(QualitySelector.pick(2.0, web, IDS)).is_equal(&"medium")
	var web_m: QualityProbe = _pc()
	web_m.is_web = true
	web_m.is_web_mobile = true
	assert_that(QualitySelector.pick(2.0, web_m, IDS)).is_equal(&"low")
	var soft: QualityProbe = _pc()
	soft.adapter_name = "llvmpipe (LLVM 15.0.7, 256 bits)"
	assert_that(QualitySelector.pick(2.0, soft, IDS)).is_equal(&"low")
	var few: QualityProbe = _pc()
	few.processor_count = 2
	assert_that(QualitySelector.pick(2.0, few, IDS)).is_equal(&"medium")


func test_default_without_benchmark() -> void:
	assert_that(QualitySelector.default_id(_pc(), IDS)).is_equal(&"high")
	var deck: QualityProbe = _pc()
	deck.is_deck = true
	assert_that(QualitySelector.default_id(deck, IDS)).is_equal(&"medium")
	assert_that(QualitySelector.pick(1.0, _pc(), [] as Array[StringName])).is_equal(&"")


func test_detect_reads_the_engine() -> void:
	var p: QualityProbe = QualityProbe.detect()
	assert_int(p.processor_count).is_equal(OS.get_processor_count())
	assert_str(p.adapter_name).is_equal(RenderingServer.get_video_adapter_name())
