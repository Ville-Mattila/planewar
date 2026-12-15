class_name AgeBand extends RefCounted
## The age prompt's stored result (06 s9.5 "Age prompt", ADR-08): only the band is kept, never the year.
## Year-only entry is conservative: the birthday is assumed not yet reached this year, so a boundary-year answer lands
## in the younger band (UX-35 adds the month question for boundary years).

enum Band { UNDER_13, AGE_13_15, AGE_16_17, ADULT }

const MIN_AGE_YEARS: int = 0
const MAX_AGE_YEARS: int = 110
const BAND_NAMES: Array[StringName] = [&"under_13", &"13_15", &"16_17", &"18_plus"]
const UPPER_AGE: Array[int] = [12, 15, 17]   ## highest age of the first three bands


## True when `year` is a plausible birth year as of `now_year`.
static func valid_year(year: int, now_year: int) -> bool:
	return year <= now_year and now_year - year <= MAX_AGE_YEARS


static func band_for(year: int, now_year: int) -> Band:
	var age: int = now_year - year - 1
	for i: int in UPPER_AGE.size():
		if age <= UPPER_AGE[i]:
			return i as Band
	return Band.ADULT


static func name_of(band: Band) -> StringName:
	return BAND_NAMES[band]


## Parses the typed text; returns -1 for anything that is not a 4-digit valid year.
static func parse_year(text: String, now_year: int) -> int:
	var t: String = text.strip_edges()
	if t.length() != 4 or not t.is_valid_int():
		return -1
	var y: int = t.to_int()
	return y if valid_year(y, now_year) else -1
