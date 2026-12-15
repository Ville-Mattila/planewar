extends GdUnitTestSuite
## AI-32 unit tests for AiDebug (05 s1.3 / s4.3 / s7.2): tag names cover every AiTag.Tag ordinal in order, unit_state reads the
## registered entity's mode and nothing for an unknown or stale id.


func test_tag_names_match_the_enum_ordinals() -> void:
	for k: String in AiTag.Tag.keys():
		assert_str(String(AiDebug.tag_name(AiTag.Tag[k]))).is_equal(k)
	assert_str(String(AiDebug.tag_name(-1))).is_equal("?")
	assert_str(String(AiDebug.tag_name(AiTag.Tag.size()))).is_equal("?")


func test_unit_state_reports_a_registered_entity() -> void:
	var d: AiDriver = AiTestKit.driver(5)
	var id: int = EntityId.make(2, 1)
	d.state.set_mode(id, AiTag.Tag.PATROL, 40)
	var r: Dictionary = AiDebug.unit_state(d.state, id)
	assert_bool(r["registered"]).is_true()
	assert_int(r["mode"]).is_equal(AiTag.Tag.PATROL)
	assert_str(String(r["tag"])).is_equal("PATROL")
	assert_int(r["mode_since"]).is_equal(40)
	assert_int(r["class"]).is_equal(0)


func test_unit_state_refuses_unknown_and_stale_ids() -> void:
	var d: AiDriver = AiTestKit.driver(5)
	var id: int = EntityId.make(2, 1)
	assert_bool(AiDebug.unit_state(d.state, EntityId.make(7, 1))["registered"]).is_false()
	assert_bool(AiDebug.unit_state(d.state, EntityId.make(2, 2))["registered"]).is_false()
	assert_bool(AiDebug.unit_state(d.state, 0)["registered"]).is_false()
