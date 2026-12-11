class_name SetupModel extends RefCounted
## Skirmish / Co-op / Custom setup rules (06 s8 table: EDITING, INVALID (reason), READY; the Lite caps notice).
## Pure: slot limits come from the caps profile dictionary (match_rules.json `caps`), floor and default from static_screens.json.

enum Status { EDITING, INVALID, READY }


## The player-slot limit of a caps profile (`lite` on web and mobile offline, `standard` on native).
static func max_slots(caps: Dictionary) -> int:
	return maxi(StaticParams.int_of(caps, "slots", 0), int(StaticParams.param("min_players")))


## The requested count clamped to [min_players, max_slots]: the stepper never leaves the legal range.
static func clamp_players(requested: int, slots_max: int) -> int:
	return clampi(requested, int(StaticParams.param("min_players")), slots_max)


## The starting count: web_default_players (1v1), clamped to the profile's slot limit.
static func default_players(slots_max: int) -> int:
	return clamp_players(int(StaticParams.param("web_default_players")), slots_max)


static func status(players: int, slots_max: int) -> Status:
	if players < int(StaticParams.param("min_players")) or players > slots_max:
		return Status.INVALID
	return Status.READY


## Locale key of the reason shown for INVALID; empty when the setup is READY.
static func reason_key(players: int, slots_max: int) -> StringName:
	return &"ui.setup.invalid.slots" if status(players, slots_max) == Status.INVALID else &""


## The Lite caps notice shows on web and mobile offline (06 s9.1 Offline caps), where the profile is lite.
static func show_cap_notice(lite: bool) -> bool:
	return lite


## Values of the cap notice line, read from the profile; missing keys read as 0.
static func cap_params(caps: Dictionary) -> Dictionary:
	return {
		"slots": StaticParams.int_of(caps, "slots", 0),
		"units": StaticParams.int_of(caps, "units", 0),
		"structures": StaticParams.int_of(caps, "structures", 0),
		"projectiles": StaticParams.int_of(caps, "projectiles", 0),
		"wrecks": StaticParams.int_of(caps, "wrecks", 0),
	}
