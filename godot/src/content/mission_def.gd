class_name MissionDef extends Def
## One campaign mission, `content/campaign/mNN_<id>.json` (02 s16.3, R0 B.1 / A-15, GD-29). A parsed value: `from_dict` never
## throws and never logs; every schema violation lands in `errors` as "<code>: <detail>" (N3 treats a non-empty list as a
## failed load), unknown keys in `unknown`. The name tables mirror enums that content may not import (`SimEvent.Kind`,
## `AlertKind`, `LandingGrade.Grade`, `OrderSpec.Kind`, 06 camera tiers); `test_mission_def.gd` pins each to its enum.

const ERR_SUN_AXIS: String = "sun_axis_unsupported"           ## R0 A-185: only "x" (or absent) is accepted in v1
const ERR_KIND: String = "unknown_kind"
const ERR_PARAM: String = "bad_param"
const ERR_ASSIST: String = "assist_not_offered"
const ERR_DUPLICATE: String = "duplicate_id"
const ERR_SHAPE: String = "bad_shape"

const OBJECTIVE_KINDS: PackedStringArray = ["TAKE_OFF", "REACH_GATES", "CLIMB_TO", "LAND", "DESTROY", "PROTECT", "BUILD", "PRODUCE",
		"HAVE_UNITS", "INCOME_RATE", "STOCKPILE", "POWER_RATIO", "CAPTURE", "HOLD", "TOW_SALVAGE", "POSSESS", "RELEASE", "ORDER",
		"DOCK_IN", "SURVIVE_UNTIL", "NO_EVENT", "CAMERA_TIER"]
const FAIL_KINDS: PackedStringArray = ["CORE_LOST", "ALLY_CORE_LOST", "ENTITY_LOST", "ENEMY_DELIVERS", "POWER_BELOW", "TIME_UP"]
const TRIGGER_KINDS: PackedStringArray = ["DIALOGUE"]
const ASSIST_TAGS: PackedStringArray = ["economy", "pilot"]
const LAND_MODES: PackedStringArray = ["auto", "manual", "any"]
const RESOURCES: PackedStringArray = ["ore", "ice"]
const CAMERA_TIERS: PackedStringArray = ["chase", "tactical", "commander"]       ## 06 s13 camera tier ids
const GRADE_NAMES: PackedStringArray = ["CRASH", "BENT", "HARD", "FAIR", "CLEAN", "ACE", "AUTO"]   ## LandingGrade.Grade order
const ORDER_NAMES: PackedStringArray = ["MOVE", "PATROL", "ATTACK", "ESCORT", "HARVEST_HERE", "HAUL", "RETURN", "HOLD", "GUARD",
		"SUPPLY_DROP", "PATROL_ROUTE", "ATTACK_VIA"]                                 ## OrderSpec.Kind order
const EVENT_NAMES: PackedStringArray = ["SPAWN", "DEATH", "HIT", "BOMB_IMPACT", "DOCKED", "SERVICED", "LAUNCHED", "ORDER_DONE",
		"ORDER_FAILED", "POSSESSED", "RELEASED", "BUILD_STARTED", "BUILD_DONE", "STRUCTURE_LOST", "LOW_POWER", "ALERT",
		"CORE_EXPOSURE", "MATCH_END", "CAP_REACHED", "WRECK_SPAWNED", "WRECK_SALVAGED", "CEILING_RELEASE", "HANDOVER",
		"PLAYER_ELIMINATED", "LOCK_ACQUIRED", "LOCK_BROKEN", "CAPTURE_PROGRESS", "CAPTURED", "SALVAGE_DELIVERED", "LANDING",
		"SHIELD_COLLAPSE", "POSSESS_REQUESTED", "CANISTER_DEPLOYED", "CANISTER_COLLECTED", "TETHERED", "UNTETHERED"]   ## SimEvent.Kind order
const ALERT_NAMES: PackedStringArray = ["CORE_UNDER_ATTACK", "CORE_EXPOSURE_WARNING", "CORE_EXPOSURE", "BASE_UNDER_ATTACK",
		"STRUCTURE_LOST", "LOW_POWER", "BOMBERS_DETECTED", "HANDOVER_REQUEST", "HARVESTER_ATTACKED", "UNIT_LOST", "ICE_LOW",
		"POLE_CONTESTED", "TEAMMATE_PING", "BUILD_DONE", "PRODUCTION_BLOCKED_CAP", "FACTORY_IDLE", "PENDING_ORDER", "LINK_WEAK",
		"ADJUTANT", "ORDER_OVERRIDDEN", "STORAGE_FULL", "TOWER_OFFLINE", "WAITING_FOR_ICE", "WAITING_FOR_ORE", "RELAY_CONTESTED",
		"RELAY_CAPTURED", "CORE_SHIELD_DOWN", "SPEND_LOCKED", "METEOR_WARN", "DUSK_WARN", "SUPPLY_AWAY", "WING_STATE"]   ## AlertKind.Kind order

## Required `params` keys per kind (numbers or strings by name); the per-key type checks live in `_check_params`.
const REQUIRED: Dictionary = {
	"REACH_GATES": "radius_m", "CLIMB_TO": "min_alt_m", "BUILD": "def", "PRODUCE": "def", "STOCKPILE": "resource amount",
	"POWER_RATIO": "min from_s to_s", "HOLD": "def seconds", "TOW_SALVAGE": "amount", "ORDER": "order", "SURVIVE_UNTIL": "s",
	"CAMERA_TIER": "tier", "PROTECT": "min_alive", "INCOME_RATE": "per_min",
	"POWER_BELOW": "ratio seconds", "TIME_UP": "s", "ENEMY_DELIVERS": "def count",
}

var map: StringName = &""
var player_slot: int = -1
var teams: Array = []                    ## [[slot, ...], ...]
var rules: Dictionary = {}               ## the raw `rules` block (start_kit, allowed_defs, adjutant, start_ore ... stay raw)
var assist_options: PackedStringArray = PackedStringArray()
var bots: Array = []
var objectives: Array = []               ## of Dictionary { id, kind, params, assist, optional }
var entities: Array = []                 ## of Dictionary { tag, def, slot, place, at_s, after, delay_s, respawn_s } (R0 A-195, checked by MissionEntities)
var fail: Array = []                     ## of Dictionary { kind, params }
var triggers: Array = []                 ## of Dictionary { at_s, do, key }
var medals: Dictionary = {}
## `rules` keys that map to GD-33 `MatchRules` fields of the same name (R0 A-185); sun_axis is checked, never stored.
var sun_period_s: float = 0.0
var sun_phase_deg: float = 0.0
var cold_trap_sunlit_mult: float = -1.0  ## negative = use economy.json's
var core_exposure_s: float = 0.0
var hard_end_s: float = 0.0
var start_ore: int = -1                  ## R0 A-200: per player, whole numbers; -1 = economy.json's
var start_ice: int = -1

const SPEC: Dictionary = {
	"n": "map", "i": "player_slot", "l": "teams bots objectives entities fail triggers", "d": "rules medals", "a": "assist_options",
	"req": "id map player_slot teams objectives fail",
}


static func from_dict(d: Dictionary) -> MissionDef:
	var m: MissionDef = MissionDef.new()
	m._read_common(d)
	m._fill(d, SPEC)
	m._read_rules()
	m._check_teams()
	m._check_objectives()
	m._check_fail()
	m._check_triggers()
	MissionEntities.check(m)
	return m


## Parses JSON text; a syntax error yields a def whose `errors` names it.
static func from_json(text: String) -> MissionDef:
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		var bad: MissionDef = MissionDef.new()
		bad.errors.append("%s: mission file is not a JSON object" % ERR_SHAPE)
		return bad
	var d: Dictionary = parsed
	return MissionDef.from_dict(d)


func is_valid() -> bool:
	return errors.is_empty()


## First error whose code (text before the colon) is `code`, "" when none.
func error_of(code: String) -> String:
	for e: String in errors:
		if e.begins_with(code + ":"):
			return e
	return ""


func _read_rules() -> void:
	sun_period_s = Def.num(rules.get("sun_period_s", 0.0))
	sun_phase_deg = Def.num(rules.get("sun_phase_deg", 0.0))
	cold_trap_sunlit_mult = Def.num(rules.get("cold_trap_sunlit_mult", -1.0))
	core_exposure_s = Def.num(rules.get("core_exposure_s", 0.0))
	hard_end_s = Def.num(rules.get("hard_end_s", 0.0))
	start_ore = _stock("start_ore")
	start_ice = _stock("start_ice")
	if rules.has("sun_axis") and not (typeof(rules["sun_axis"]) == TYPE_STRING and str(rules["sun_axis"]) == "x"):
		errors.append("%s: rules.sun_axis must be \"x\" (v1), got %s" % [ERR_SUN_AXIS, str(rules["sun_axis"])])


# A whole `rules` number, -1 when absent or refused (`MissionEntities.check` then records the error).
func _stock(key: String) -> int:
	return roundi(Def.num(rules[key])) if rules.has(key) and MissionEntities.is_whole(rules[key]) else -1


## Every slot on `teams`, in file order.
func team_slots() -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for t: Variant in teams:
		if typeof(t) == TYPE_ARRAY:
			out.append_array(Def._ints(t))
	return out


## Index in `teams` of the team `slot` is on, -1 when on none.
func team_of(slot: int) -> int:
	for i: int in teams.size():
		if typeof(teams[i]) == TYPE_ARRAY and Def._ints(teams[i]).has(slot):
			return i
	return -1


## The slots that get the standard start kit: every slot on `teams` when `rules.start_kit` is null or absent (A-195 (4)).
func kit_slots() -> PackedInt32Array:
	var kit: Variant = rules.get("start_kit")
	return Def._ints(kit) if typeof(kit) == TYPE_ARRAY else team_slots()


func has_objective(oid: String) -> bool:
	for o: Variant in objectives:
		if typeof(o) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = o
		if str(d.get("id", "")) == oid:
			return true
	return false


func _check_teams() -> void:
	var found: bool = false
	for t: Variant in teams:
		if typeof(t) != TYPE_ARRAY:
			errors.append("%s: teams must be an array of slot arrays" % ERR_SHAPE)
			return
		var members: Array = t
		for s: Variant in members:
			if typeof(s) == TYPE_FLOAT or typeof(s) == TYPE_INT:
				found = found or roundi(Def.num(s)) == player_slot
	if not found and not teams.is_empty():
		errors.append("%s: player_slot %d is on no team" % [ERR_SHAPE, player_slot])


func _check_objectives() -> void:
	var seen: Dictionary = {}
	for o: Variant in objectives:
		if typeof(o) != TYPE_DICTIONARY:
			errors.append("%s: objective is not an object" % ERR_SHAPE)
			continue
		var od: Dictionary = o
		var oid: String = str(od.get("id", ""))
		var kind: String = str(od.get("kind", ""))
		if oid.is_empty() or seen.has(oid):
			errors.append("%s: objective id '%s' is empty or repeated" % [ERR_DUPLICATE, oid])
		seen[oid] = true
		if not OBJECTIVE_KINDS.has(kind):
			errors.append("%s: objective '%s' kind '%s'" % [ERR_KIND, oid, kind])
			continue
		var tag: String = str(od.get("assist", ""))
		if not tag.is_empty() and not ASSIST_TAGS.has(tag):
			errors.append("%s: objective '%s' assist tag '%s'" % [ERR_KIND, oid, tag])
		elif not tag.is_empty() and not assist_options.has(tag):
			errors.append("%s: objective '%s' is tagged '%s' but assist_options omits it" % [ERR_ASSIST, oid, tag])
		_check_params(oid, kind, _params(od))


func _check_fail() -> void:
	for f: Variant in fail:
		if typeof(f) != TYPE_DICTIONARY:
			errors.append("%s: fail entry is not an object" % ERR_SHAPE)
			continue
		var fd: Dictionary = f
		var kind: String = str(fd.get("kind", ""))
		if not FAIL_KINDS.has(kind):
			errors.append("%s: fail kind '%s'" % [ERR_KIND, kind])
			continue
		_check_params(kind, kind, _params(fd))


func _check_triggers() -> void:
	for t: Variant in triggers:
		var td: Dictionary = t if typeof(t) == TYPE_DICTIONARY else {}
		var key: String = str(td.get("key", ""))
		if not TRIGGER_KINDS.has(str(td.get("do", ""))) or not td.has("at_s") or not key.begins_with("campaign_"):
			errors.append("%s: trigger needs at_s, do (DIALOGUE) and a campaign_ key" % ERR_PARAM)


static func _params(d: Dictionary) -> Dictionary:
	var p: Variant = d.get("params", {})
	var out: Dictionary = {}
	if typeof(p) == TYPE_DICTIONARY:
		out = p
	return out


func _check_params(who: String, kind: String, p: Dictionary) -> void:
	for key: String in str(REQUIRED.get(kind, "")).split(" ", false):
		if not p.has(key):
			errors.append("%s: %s needs param '%s'" % [ERR_PARAM, who, key])
	_check_enum(who, p, "mode", LAND_MODES)
	_check_enum(who, p, "resource", RESOURCES)
	_check_enum(who, p, "tier", CAMERA_TIERS)
	_check_enum(who, p, "min_grade", GRADE_NAMES)
	_check_enum(who, p, "order", ORDER_NAMES)
	_check_enum(who, p, "event", EVENT_NAMES)
	_check_enum(who, p, "alert", ALERT_NAMES)
	if kind == "NO_EVENT" and not (p.has("event") or p.has("alert")):
		errors.append("%s: %s needs 'event' or 'alert'" % [ERR_PARAM, who])
	if kind == "REACH_GATES" and not (p.has("features") or p.has("points")):
		errors.append("%s: %s needs 'features' or 'points'" % [ERR_PARAM, who])


func _check_enum(who: String, p: Dictionary, key: String, names: PackedStringArray) -> void:
	if p.has(key) and not names.has(str(p[key])):
		errors.append("%s: %s param '%s' = '%s'" % [ERR_PARAM, who, key, str(p[key])])
