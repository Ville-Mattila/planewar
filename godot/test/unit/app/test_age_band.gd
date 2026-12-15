extends GdUnitTestSuite
## APP-01: the age prompt's band (06 s9.5): only the band is stored; year-only entry is conservative.


func test_bands_by_year() -> void:
	assert_int(AgeBand.band_for(2020, 2026)).is_equal(AgeBand.Band.UNDER_13)
	assert_int(AgeBand.band_for(2013, 2026)).is_equal(AgeBand.Band.UNDER_13)   # 12 or 13: the younger band
	assert_int(AgeBand.band_for(2012, 2026)).is_equal(AgeBand.Band.AGE_13_15)
	assert_int(AgeBand.band_for(2010, 2026)).is_equal(AgeBand.Band.AGE_13_15)
	assert_int(AgeBand.band_for(2009, 2026)).is_equal(AgeBand.Band.AGE_16_17)
	assert_int(AgeBand.band_for(2008, 2026)).is_equal(AgeBand.Band.AGE_16_17)
	assert_int(AgeBand.band_for(2007, 2026)).is_equal(AgeBand.Band.ADULT)
	assert_int(AgeBand.band_for(1980, 2026)).is_equal(AgeBand.Band.ADULT)


func test_names_are_the_stored_values() -> void:
	assert_array(AgeBand.BAND_NAMES).is_equal([&"under_13", &"13_15", &"16_17", &"18_plus"])
	assert_that(AgeBand.name_of(AgeBand.Band.ADULT)).is_equal(&"18_plus")


func test_parse_year_rejects_everything_but_a_valid_year() -> void:
	assert_int(AgeBand.parse_year("1990", 2026)).is_equal(1990)
	assert_int(AgeBand.parse_year(" 1990 ", 2026)).is_equal(1990)
	assert_int(AgeBand.parse_year("", 2026)).is_equal(-1)
	assert_int(AgeBand.parse_year("19", 2026)).is_equal(-1)
	assert_int(AgeBand.parse_year("abcd", 2026)).is_equal(-1)
	assert_int(AgeBand.parse_year("2027", 2026)).is_equal(-1)   # born in the future
	assert_int(AgeBand.parse_year("1900", 2026)).is_equal(-1)   # older than MAX_AGE_YEARS
	assert_bool(AgeBand.valid_year(2026, 2026)).is_true()
