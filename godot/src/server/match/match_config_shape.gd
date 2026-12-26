class_name MatchConfigShape extends RefCounted
## What `tools/schemas/match_config.schema.json` refuses, enforced at runtime (NET-22; the schema itself only runs in a
## Python test): types, integers, unknown keys and roles, and the ranges. `test/net/server/fixtures/match_config_cases.json`
## is run against both, so they cannot drift. Checks that need content (ids, slot layout) are `MatchConfig.validate`'s.

const UUID_PATTERN: String = "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"
const PLAYERS_MAX: int = 12
const NAME_CHARS_MAX: int = 24
## key -> [minimum, maximum]; the windows, grace and spectator numbers are match_rules.schema.json's.
const INT_RANGES: Dictionary = {"team_count": [1, 8], "spectator_delay_ticks": [0, 3600], "spectators_max": [0, 16]}
const NUMBER_RANGES: Dictionary = {"join_window_s": [0, 600], "load_timeout_s": [0, 600], "countdown_s": [0, 60],
		"reconnect_grace_s": [0, 600], "doctrine_pick_s": [0, 600], "rating_weight": [0, 1]}
const NULLABLE_RANGES: Dictionary = {"core_exposure_s": [0, 7200], "hard_end_s": [0, 7200], "fill_after_s": [0, 600]}
const BOOL_KEYS: PackedStringArray = ["doctrine_blind", "vs_bot", "ranked", "debug_commands", "allow_all_chat",
		"moving_sun", "replay"]
const STRING_KEYS: PackedStringArray = ["mode", "map_id", "caps_profile", "adjutant_policy", "bot_tier"]
const PLAYER_INT_RANGES: Dictionary = {"slot": [0, 7], "team": [0, 7], "doctrine": [0, 255], "input_class": [0, 2]}
const PLAYER_ENUMS: Dictionary = {"adjutant": ["off", "economy", "full"], "role": ["player", "spectator", "admin"]}


## Every shape problem of the allocation object `d`; empty when the schema would accept it.
static func errors_of(d: Dictionary) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for key: Variant in d:
		var name: String = str(key)
		if not _top_ok(name, d[key]):
			var _a: bool = out.push_back("bad %s" % name)
	return out


## True when `v` is a finite number inside `range_of` ([minimum, maximum]).
static func in_range(v: Variant, range_of: Array) -> bool:
	if not (v is float or v is int):
		return false
	var x: float = float(str(v)) if v is int else v
	var lo: int = range_of[0]
	var hi: int = range_of[1]
	return is_finite(x) and x >= float(lo) and x <= float(hi)


static func is_uuid(s: String) -> bool:
	var re: RegEx = RegEx.create_from_string(UUID_PATTERN)
	var m: RegExMatch = re.search(s)
	return m != null and m.get_string().length() == s.length()


static func _whole(v: Variant, range_of: Array) -> bool:
	if not in_range(v, range_of):
		return false
	var x: float = float(str(v)) if v is int else v
	return x == floorf(x)


static func _top_ok(name: String, v: Variant) -> bool:
	if INT_RANGES.has(name):
		var r: Array = INT_RANGES[name]
		return _whole(v, r)
	if NUMBER_RANGES.has(name):
		var r: Array = NUMBER_RANGES[name]
		return in_range(v, r)
	if NULLABLE_RANGES.has(name):
		var r: Array = NULLABLE_RANGES[name]
		return v == null or in_range(v, r)
	if BOOL_KEYS.has(name):
		return v is bool
	if STRING_KEYS.has(name):
		return v is String
	match name:
		"match_id":
			return v is String and is_uuid(str(v))
		"slots":
			return _slots_ok(v)
		"players":
			return _players_ok(v)
	return false


static func _slots_ok(v: Variant) -> bool:
	if not v is Array:
		return false
	var list: Array = v
	var seen: Dictionary[int, bool] = {}
	for s: Variant in list:
		if not _whole(s, [0, 7]):
			return false
		seen[roundi(float(str(s)))] = true
	return not list.is_empty() and seen.size() == list.size()


static func _players_ok(v: Variant) -> bool:
	if not v is Array:
		return false
	var list: Array = v
	if list.size() > PLAYERS_MAX:
		return false
	var users: Dictionary[String, bool] = {}
	for p: Variant in list:
		if not p is Dictionary:
			return false
		var d: Dictionary = p
		if not d.has("slot") or not d.has("team") or not d.has("user_id"):
			return false
		for key: Variant in d:
			if not _player_key_ok(str(key), d[key]):
				return false
		var user: String = str(d["user_id"]).to_lower()
		if users.has(user):   # one user, one entry: the schema cannot say this
			return false
		users[user] = true
	return true


static func _player_key_ok(name: String, v: Variant) -> bool:
	if PLAYER_INT_RANGES.has(name):
		var r: Array = PLAYER_INT_RANGES[name]
		return _whole(v, r)
	if PLAYER_ENUMS.has(name):
		var allowed: Array = PLAYER_ENUMS[name]
		return v is String and allowed.has(v)
	if name == "display_name":
		return v is String and str(v).length() <= NAME_CHARS_MAX
	if name == "chat_allowed" or name == "analytics_opt_out":   # JoinToken flags, set by FleetManager
		return v is bool
	return name == "user_id" and v is String and is_uuid(str(v))
