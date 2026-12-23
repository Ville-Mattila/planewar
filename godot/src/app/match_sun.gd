class_name MatchSun extends RefCounted
## UX-69 (AI-25 acceptance_append): the match's moving sun. `MatchRules.sun_period_s` / `sun_phase_deg` give the sun the sim's
## own `SunPath` turns; the sky follows it (`dir_at`) and the bots' `EconomyManager` is told the same two numbers
## (`tell_bots`) so its solar-site rule reads the sun the sim uses. A period of 0 is the fixed +Z sun (nothing to tell).
## Pure statics over a `MatchRules`, no state.


## Unit direction towards the sun `tick` ticks into the match.
static func dir_at(rules: MatchRules, tick: int) -> Vector3:
	return SunPath.dir_at(rules.sun_period_s, float(tick) / float(maxi(rules.tick_hz, 1)), rules.sun_phase_deg)


## The driver's Commander economy (null when the driver has none), through `AiDriver.bot_brain()` (AI-28).
static func economy_of(driver: AiDriver) -> EconomyManager:
	if driver == null:
		return null
	var cb: CommanderBrain = driver.bot_brain() as CommanderBrain
	return cb.economy if cb != null else null


## `EconomyManager.set_sun(period, phase)` of `driver` from `rules`; false when the driver has no economy.
static func tell_bots(driver: AiDriver, rules: MatchRules) -> bool:
	var e: EconomyManager = economy_of(driver)
	if e == null:
		return false
	e.set_sun(rules.sun_period_s, rules.sun_phase_deg)
	return true


## FEAT-32 (08 I-24): pushes the Earth Clock for `tick` into a match whose mode has `core_exposure_s` (a mode without
## one keeps the full Earth). The match view calls it each frame; `EarthClock.reset()` runs on teardown.
static func apply_earth_clock(rules: MatchRules, tick: int) -> void:
	EarthClock.apply(float(tick) / float(maxi(rules.tick_hz, 1)), rules.core_exposure_s)
