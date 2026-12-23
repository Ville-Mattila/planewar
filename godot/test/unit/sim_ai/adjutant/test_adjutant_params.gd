extends GdUnitTestSuite
## AI-29 (05 s8): the `adjutant_*` rows as `AdjutantParams` reads them: cadence, rate, reserves, the caretaker delay and
## what each profile does under the toggles (forbidden toggles are ignored).

const A: int = AdjutantParams.ASSIST
const C: int = AdjutantParams.CARETAKER
const E: int = AdjutantParams.ECONOMY
const ALL: int = AdjutantParams.TOGGLES_ALL


func _params() -> AdjutantParams:
	return AdjutantParams.from_content(Ai16Kit.content(), Ai23Kit.params())


func test_the_shipped_rows_read() -> void:
	var p: AdjutantParams = _params()
	assert_object(p).is_not_null()
	assert_array(Array(p.period_ticks)).contains_exactly([30, 30, 30])
	assert_array(Array(p.governor.rate_per_min)).contains_exactly([20, 20, 20])
	assert_array(Array(p.ore_reserve)).contains_exactly([300, 300, 300])
	assert_array(Array(p.ice_reserve)).contains_exactly([200, 200, 200])
	assert_int(p.grace_ticks).is_equal(120 * 30)


func test_a_content_without_the_rows_has_no_adjutant() -> void:
	var c: ContentSet = ContentSet.new()
	c.rules = Ai16Kit.content().rules
	c.match_rules = Ai16Kit.content().match_rules
	assert_object(AdjutantParams.from_content(c, Ai23Kit.params())).is_null()


func test_rules_and_jobs_per_profile_and_toggle() -> void:
	var p: AdjutantParams = _params()
	var eco: int = EconomyManager.RULE_POWER | EconomyManager.RULE_STORAGE
	var full: int = eco | EconomyManager.RULE_ICE
	assert_int(p.rules_of(A, ALL)).is_equal(full | EconomyManager.RULE_DEFENCE | EconomyManager.RULE_EXPANSION)
	assert_int(p.rules_of(A, AdjutantParams.TOGGLE_ECONOMY)).is_equal(full)
	assert_int(p.rules_of(A, 0)).is_equal(0)
	assert_int(p.rules_of(E, ALL)).is_equal(eco)                         # no Ice Extractor, tower or Outpost (R0 O-6)
	assert_int(p.rules_of(C, 0)).is_equal(full | EconomyManager.RULE_DEFENCE)   # system profile: toggles ignored, never expands
	assert_int(p.jobs_of(A, ALL)).is_equal(AdjutantParams.DO_HARVEST | AdjutantParams.DO_REQUEUE)
	assert_int(p.jobs_of(E, AdjutantParams.TOGGLE_REPLENISH)).is_equal(AdjutantParams.DO_REQUEUE)
	assert_int(p.jobs_of(C, 0)).is_equal(AdjutantParams.DO_HARVEST | AdjutantParams.DO_REQUEUE | AdjutantParams.DO_MILITARY)
