extends GdUnitTestSuite
## FEAT-32: Earth Clock ramp (08 I-24): crescent -> full and earthshine 60 % -> 100 % over core_exposure_s.


func test_progress_is_a_clamped_fraction_of_exposure() -> void:
	assert_float(EarthClock.progress(0.0, 1200.0)).is_equal(0.0)
	assert_float(EarthClock.progress(400.0, 1200.0)).is_equal_approx(1.0 / 3.0, 0.0001)
	assert_float(EarthClock.progress(1200.0, 1200.0)).is_equal(1.0)
	assert_float(EarthClock.progress(5000.0, 1200.0)).is_equal(1.0)
	assert_float(EarthClock.progress(-5.0, 1200.0)).is_equal(0.0)


func test_no_exposure_clock_means_full() -> void:
	assert_float(EarthClock.progress(100.0, 0.0)).is_equal(1.0)
	assert_float(EarthClock.progress(100.0, -1.0)).is_equal(1.0)


func test_one_v_one_and_long_form_scale_with_their_own_exposure() -> void:
	assert_float(EarthClock.progress(600.0, 1200.0)).is_equal(0.5)    # 1v1: 20:00
	assert_float(EarthClock.progress(900.0, 1800.0)).is_equal(0.5)    # long-form: 30:00


func test_phase_waxes_from_crescent_to_full() -> void:
	assert_float(EarthClock.lit_fraction(0.0)).is_equal(EarthClock.CRESCENT_LIT)
	assert_float(EarthClock.lit_fraction(1.0)).is_equal(1.0)
	assert_float(EarthClock.lit_fraction(1.0 / 3.0)).is_less(EarthClock.lit_fraction(2.0 / 3.0))
	assert_float(EarthClock.lit_fraction(0.5)).is_equal_approx((EarthClock.CRESCENT_LIT + 1.0) * 0.5, 0.0001)


func test_earthshine_rises_from_60_to_100_percent() -> void:
	assert_float(EarthClock.shine(0.0)).is_equal(0.6)
	assert_float(EarthClock.shine(1.0)).is_equal(1.0)
	assert_float(EarthClock.shine(0.5)).is_equal_approx(0.8, 0.0001)
	assert_float(EarthClock.shine(2.0)).is_equal(1.0)


func test_apply_records_the_pushed_progress_and_reset_returns_to_full() -> void:
	## Headless cannot read global uniforms back, so `current_progress` is the observable push.
	EarthClock.reset()
	assert_float(EarthClock.current_progress()).is_equal(1.0)
	EarthClock.apply(400.0, 1200.0)
	assert_float(EarthClock.current_progress()).is_equal_approx(1.0 / 3.0, 0.0001)
	EarthClock.apply_progress(0.5)
	assert_float(EarthClock.current_progress()).is_equal(0.5)
	EarthClock.apply(100.0, 0.0)   # no clock: full
	assert_float(EarthClock.current_progress()).is_equal(1.0)
	EarthClock.apply(0.0, 1200.0)
	assert_float(EarthClock.current_progress()).is_equal(0.0)
	EarthClock.reset()
	assert_float(EarthClock.current_progress()).is_equal(1.0)


func test_shaders_read_the_globals() -> void:
	assert_str(FileAccess.get_file_as_string(MoonLight.INCLUDE_PATH)).contains("global uniform float earth_shine;")
	assert_str(FileAccess.get_file_as_string(SkyMoon.SHADER_PATH)).contains("global uniform float earth_lit;")
