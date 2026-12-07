extends GdUnitTestSuite
## Unit tests for assists/assist_profile.gd: the tier rule and per-tier assist set (06 s2.4, s3.6, R0 C3-23).

const TOUCH: int = InputClass.Kind.TOUCH
const PAD: int = InputClass.Kind.GAMEPAD
const PTR: int = InputClass.Kind.POINTER


func test_ranked_tier_is_min_of_match_and_active() -> void:
	assert_int(AssistProfile.build(TOUCH, PTR, true, {}).tier).is_equal(AssistProfile.Tier.RAW)
	assert_int(AssistProfile.build(PTR, TOUCH, true, {}).tier).is_equal(AssistProfile.Tier.RAW)
	assert_int(AssistProfile.build(TOUCH, PAD, true, {}).tier).is_equal(AssistProfile.Tier.STANDARD)
	assert_int(AssistProfile.build(TOUCH, TOUCH, true, {}).tier).is_equal(AssistProfile.Tier.FULL)


func test_ranked_ignores_the_tier_pref() -> void:
	var p: AssistProfile = AssistProfile.build(PTR, PTR, true, {"tier": 2, "bomb_release": true, "auto_level": true})
	assert_int(p.tier).is_equal(AssistProfile.Tier.RAW)
	assert_bool(p.auto_level).is_false()
	assert_bool(p.bomb_release).is_false()
	assert_float(p.aim_assist_deg).is_equal(0.0)


func test_offline_uses_active_class_and_allows_the_tier_pref() -> void:
	assert_int(AssistProfile.build(-1, PAD, false, {}).tier).is_equal(AssistProfile.Tier.STANDARD)
	assert_int(AssistProfile.build(-1, PTR, false, {"tier": 2}).tier).is_equal(AssistProfile.Tier.FULL)


func test_full_tier_defaults() -> void:
	var p: AssistProfile = AssistProfile.build(TOUCH, TOUCH, true, {})
	assert_int(p.steer).is_equal(AssistProfile.Steer.ARCADE)
	assert_bool(p.auto_level).is_true()
	assert_bool(p.auto_throttle).is_true()
	assert_bool(p.cruise).is_true()
	assert_bool(p.bomb_release).is_true()
	assert_bool(p.auto_dock).is_true()
	assert_float(p.aim_assist_deg).is_equal(6.0)
	assert_float(p.aim_assist_k).is_equal(0.4)


func test_standard_tier_defaults() -> void:
	var p: AssistProfile = AssistProfile.build(PAD, PAD, true, {})
	assert_int(p.steer).is_equal(AssistProfile.Steer.DIRECT)
	assert_bool(p.auto_level).is_true()
	assert_bool(p.auto_throttle).is_false()
	assert_bool(p.cruise).is_false()
	assert_bool(p.bomb_release).is_false()
	assert_float(p.aim_assist_deg).is_equal(3.0)
	assert_float(p.aim_assist_k).is_equal(0.25)
	assert_bool(AssistProfile.build(PAD, PAD, true, {"auto_throttle": true}).auto_throttle).is_true()


func test_raw_pointer_defaults_and_dock_opt_in() -> void:
	var p: AssistProfile = AssistProfile.build(PTR, PTR, true, {"auto_dock": true})
	assert_int(p.steer).is_equal(AssistProfile.Steer.MOUSE_AIM)
	assert_bool(p.auto_dock).is_false()   # ranked: Raw never docks by assist
	assert_bool(AssistProfile.build(-1, PTR, false, {"auto_dock": true}).auto_dock).is_true()
	assert_bool(AssistProfile.build(-1, PTR, false, {}).auto_dock).is_false()


func test_steer_and_invert_prefs_apply_in_ranked() -> void:
	var p: AssistProfile = AssistProfile.build(PTR, PTR, true, {"steer": AssistProfile.Steer.DIRECT, "invert_pitch": true})
	assert_int(p.steer).is_equal(AssistProfile.Steer.DIRECT)
	assert_bool(p.invert_pitch).is_true()


func test_cruise_is_touch_default_only() -> void:
	assert_bool(AssistProfile.build(PTR, PTR, false, {"tier": 2}).cruise).is_false()
	assert_bool(AssistProfile.build(PTR, PTR, false, {"tier": 2, "cruise": true}).cruise).is_true()
