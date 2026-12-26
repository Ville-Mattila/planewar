class_name MatchConfig extends RefCounted
## One match's allocation (04 s9.3, R0 C2-12; NET-22): what FleetManager (or a listen host) hands the match process.
## Mirrors `tools/schemas/match_config.schema.json`. Not the sim's `MatchRules` nor `match_rules.json`. Timers and policy
## travel in the config, so the process needs no lookup and a custom host's edits travel with the match; `for_mode` takes
## the defaults from modes.json / match_rules.json. `players` (humans only) are parallel arrays; every slot of `slots`
## without a connected human becomes a bot of `bot_tier` when the lobby closes.

const MAP_IDS: PackedStringArray = ["cradle", "anvil", "rimewater", "tiny_test"]
const ADJUTANT_RANKS: PackedStringArray = ["off", "economy", "full"]   ## least to most permissive
const DOCTRINE_PICK_IN_LOBBY: int = 255
const _FLOAT_KEYS: PackedStringArray = ["join_window_s", "load_timeout_s", "countdown_s", "reconnect_grace_s",
		"doctrine_pick_s", "fill_after_s", "rating_weight"]
const _INT_KEYS: PackedStringArray = ["team_count", "spectator_delay_ticks", "spectators_max"]
const _BOOL_KEYS: PackedStringArray = ["doctrine_blind", "vs_bot", "ranked", "debug_commands", "allow_all_chat",
		"moving_sun", "replay"]
const _REQUIRED: PackedStringArray = ["mode", "map_id", "team_count", "slots", "caps_profile", "core_exposure_s",
		"hard_end_s", "join_window_s", "load_timeout_s", "countdown_s", "reconnect_grace_s", "adjutant_policy", "bot_tier"]

var match_id: String = ""
var mode: StringName = &""
var map_id: String = ""
var team_count: int = 2
var slots: PackedInt32Array = PackedInt32Array()
var player_slot: PackedInt32Array = PackedInt32Array()
var player_team: PackedInt32Array = PackedInt32Array()
var player_doctrine: PackedInt32Array = PackedInt32Array()   ## index into doctrines.json; 255 = pick in LOBBY
var player_name: PackedStringArray = PackedStringArray()
var player_adjutant: PackedStringArray = PackedStringArray()   ## preference: off | economy | full (O-6)
var player_user_id: PackedStringArray = PackedStringArray()   ## UUID, unique per player (the JoinToken's user)
var caps_profile: StringName = &"standard"
var core_exposure_s: float = -1.0            ## -1 = JSON null (never fires)
var hard_end_s: float = -1.0
var join_window_s: float = 0.0
var load_timeout_s: float = 0.0
var countdown_s: float = 0.0
var reconnect_grace_s: float = 0.0          ## the abandon rule's "all humans gone" window (04 s8)
var doctrine_pick_s: float = 0.0
var doctrine_blind: bool = true
var adjutant_policy: StringName = &"off"
var ranked: bool = false                    ## the later ranked ladder: no Adjutant (V-ADJ)
var debug_commands: bool = false            ## V-DBG
var fill_after_s: float = -1.0
var vs_bot: bool = false
var rating_weight: float = 1.0
var bot_tier: StringName = &"normal"
var spectator_delay_ticks: int = 0
var spectators_max: int = 0
var allow_all_chat: bool = false
var moving_sun: bool = false
var replay: bool = true
var errors: PackedStringArray = PackedStringArray()


func ok() -> bool:
	return errors.is_empty()


## A config from the allocation's JSON object; `errors` names every problem (never throws).
static func from_dict(d: Dictionary, content: ContentSet) -> MatchConfig:
	var c: MatchConfig = MatchConfig.new()
	for key: String in _REQUIRED:
		if not d.has(key):
			var _m: bool = c.errors.push_back("missing %s" % key)
	c.errors.append_array(MatchConfigShape.errors_of(d))
	if not c.errors.is_empty():
		return c
	c._read(d)
	var m: ModeDef = mode_def(c.mode, content)
	if not d.has("doctrine_pick_s") and m != null:
		c.doctrine_pick_s = _pick_window(m, content)     # the def is the default; the allocation may override
	if not d.has("doctrine_blind") and m != null:
		c.doctrine_blind = m.doctrine_pick != &"each_human"
	c.errors.append_array(c.validate(content))
	return c


## The defaults of mode `mode_id` for `player_count` slots (`modes.json` slots_by_player_count, two teams), timers from
## modes.json and match_rules.json. A mode with a lobby pick gets `doctrine_pick_s` and is blind unless each human picks
## openly (coop). `errors` on a bad mode/count.
static func for_mode(mode_id: StringName, map: String, player_count: int, content: ContentSet) -> MatchConfig:
	var c: MatchConfig = MatchConfig.new()
	c.mode = mode_id
	c.map_id = map
	var m: ModeDef = mode_def(mode_id, content)
	var layout: Array = _array(content.slots_by_player_count.get(str(player_count)))
	for v: Variant in layout:
		var _a: bool = c.slots.push_back(_int(v))
	var mr: MatchRulesDef = content.match_rules
	c.join_window_s = mr.join_window_s
	c.load_timeout_s = mr.load_timeout_s
	c.countdown_s = mr.countdown_s
	c.reconnect_grace_s = mr.reconnect_grace_s
	c.spectator_delay_ticks = mr.spectator_delay_ticks
	c.spectators_max = mr.spectators_max
	c.debug_commands = content.rules.debug_commands
	if m != null:
		c.core_exposure_s = m.core_exposure_s
		c.hard_end_s = m.hard_end_s
		c.fill_after_s = m.fill_after_s
		c.rating_weight = m.fill_rating_weight
		c.caps_profile = m.caps if m.caps != &"host" else &"standard"
		c.adjutant_policy = StringName(ADJUTANT_RANKS[_max_rank(m)])
		c.doctrine_pick_s = _pick_window(m, content)
		c.doctrine_blind = m.doctrine_pick != &"each_human"
	c.errors = c.validate(content)
	return c


## Seats a human: player `slot` on `team`, `doctrine` an index into doctrines.json or 255. `user_id` is required by
## `validate`: a UUID no other player of the match has.
func add_player(slot: int, team: int, doctrine: int = DOCTRINE_PICK_IN_LOBBY, display_name: String = "",
		user_id: String = "") -> void:
	var _a: bool = player_slot.push_back(slot)
	var _b: bool = player_team.push_back(team)
	var _c: bool = player_doctrine.push_back(doctrine)
	var _d: bool = player_name.push_back(display_name)
	var _e: bool = player_user_id.push_back(user_id)
	var _f: bool = player_adjutant.push_back("off")


## The Adjutant preference (off | economy | full, O-6) of the player seated at `slot`.
func set_adjutant(slot: int, preference: String) -> void:
	var i: int = player_slot.find(slot)
	if i >= 0:
		player_adjutant[i] = preference


## The team of `slot`: the player's, else by position in the sorted slot layout (equal consecutive blocks, R0 B.6).
func team_of(slot: int) -> int:
	var i: int = player_slot.find(slot)
	if i >= 0:
		return player_team[i]
	var sorted: PackedInt32Array = slots.duplicate()
	sorted.sort()
	var at: int = sorted.find(slot)
	return floori(float(at * team_count) / float(sorted.size())) if at >= 0 else -1


## Every problem with this config; empty when it is usable.
func validate(content: ContentSet) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	var m: ModeDef = mode_def(mode, content)
	if m == null:
		var _a: bool = out.push_back("unknown mode %s" % mode)
	if not map_allowed(map_id, OS.is_debug_build()):
		var _b: bool = out.push_back("unknown map_id %s" % map_id)
	_validate_numbers(out)
	if not match_id.is_empty() and not MatchConfigShape.is_uuid(match_id):
		var _j: bool = out.push_back("match_id is not a UUID")
	if debug_commands and (ranked or not match_id.is_empty()):
		var _k: bool = out.push_back("debug_commands in a ranked or allocated match")
	var caps: Variant = content.match_rules.caps.get(caps_profile)
	if not caps is CapsDef:
		var _c: bool = out.push_back("unknown caps_profile %s" % caps_profile)
	else:
		var cd: CapsDef = caps
		if slots.size() > cd.slots:
			var _d: bool = out.push_back("%d slots exceed caps_profile %s" % [slots.size(), caps_profile])
	if slots.is_empty():
		var _e: bool = out.push_back("no slots")
	var seen: Dictionary[int, bool] = {}
	for s: int in slots:
		if s < 0 or s >= PlayerTable.SLOTS or seen.has(s):
			var _f: bool = out.push_back("bad or repeated slot %d" % s)
		seen[s] = true
	if team_count < 1 or team_count > PlayerTable.TEAMS:
		var _g: bool = out.push_back("team_count %d" % team_count)
	_validate_players(out, content)
	if String(mode).begins_with("pvp_") and team_count > 2:     # eliminated players would watch live (R0 A-209 (3))
		var _t: bool = out.push_back("%s with %d teams needs a ruling on the spectator delay" % [mode, team_count])
	var rank: int = ADJUTANT_RANKS.find(String(adjutant_policy))
	if rank < 0 or (m != null and rank > _max_rank(m)):
		var _h: bool = out.push_back("adjutant_policy %s is not allowed in %s" % [adjutant_policy, mode])
	if not is_tier(bot_tier, content):
		var _i: bool = out.push_back("bot_tier %s is not a bot_profiles.json tier" % bot_tier)
	return out


## `tiny_test` (04 s2.3: tests only, though it ships in the export) needs a debug build.
static func map_allowed(map: String, debug_build: bool) -> bool:
	return MAP_IDS.has(map) and (debug_build or map != "tiny_test")


# Ranges for a config built or edited in code; -1 is the null of the three nullable timers.
func _validate_numbers(out: PackedStringArray) -> void:
	for table: Dictionary in [MatchConfigShape.INT_RANGES, MatchConfigShape.NUMBER_RANGES, MatchConfigShape.NULLABLE_RANGES]:
		for key: String in table:
			var v: float = float(str(get(key)))
			var range_of: Array = table[key]
			var unset: bool = MatchConfigShape.NULLABLE_RANGES.has(key) and v == -1.0
			if not unset and not MatchConfigShape.in_range(get(key), range_of):
				var _a: bool = out.push_back("%s %s is out of range" % [key, v])


func _validate_players(out: PackedStringArray, content: ContentSet) -> void:
	var seen: Dictionary[int, bool] = {}
	var users: Dictionary[String, bool] = {}
	for i: int in player_slot.size():
		var user: String = player_user_id[i].to_lower()
		if not MatchConfigShape.is_uuid(user) or users.has(user):
			var _u: bool = out.push_back("player user_id is not a unique UUID")
		users[user] = true
		var s: int = player_slot[i]
		if not slots.has(s) or seen.has(s):
			var _a: bool = out.push_back("player slot %d is not a free slot of the match" % s)
		seen[s] = true
		if player_team[i] < 0 or player_team[i] >= team_count:
			var _b: bool = out.push_back("player team %d" % player_team[i])
		var doc: int = player_doctrine[i]
		if doc != DOCTRINE_PICK_IN_LOBBY and (doc < 0 or doc >= content.doctrines.size()):
			var _c: bool = out.push_back("player doctrine %d" % doc)


## True when `id` is a tier row (easy .. brutal) that bot_profiles.json ships (R0 A-181).
static func is_tier(id: StringName, content: ContentSet) -> bool:
	if not ProductionParams.TIERS.has(String(id)):
		return false
	for b: BotProfileDef in content.bot_profiles:
		if b.id == id:
			return true
	return false


static func mode_def(id: StringName, content: ContentSet) -> ModeDef:
	for m: ModeDef in content.modes:
		if m.id == id:
			return m
	return null


## The sim rules of this match: the mode's, with this config's timers, caps, Adjutant and debug settings.
func match_rules(content: ContentSet) -> MatchRules:
	var r: MatchRules = MatchRules.from_defs(mode_def(mode, content), content.match_rules, content.rules, caps_profile)
	r.core_exposure_s = core_exposure_s
	r.hard_end_s = hard_end_s
	r.adjutant_allowed = adjutant_policy
	r.ranked = ranked
	r.debug_commands = debug_commands
	return r


## ALLOCATED -> LOBBY (04 s8): a world with this config's map and rules, no players yet; null when the map fails to load.
func new_world(content: ContentSet, seed_value: int) -> SimWorld:
	var map: MapDef = null
	for d: MapDef in content.maps:
		if d.id == StringName(map_id):
			map = d
	if map == null:
		map = MapDef.new()
		map.id = StringName(map_id)
	var w: SimWorld = SimWorld.new(content)
	var res: Result = w.load_map(map, seed_value, match_rules(content))
	if not res.ok:
		Log.error(&"server", "MatchConfig: %s" % res.message)
		return null
	return w


func _read(d: Dictionary) -> void:
	match_id = str(d.get("match_id", ""))
	mode = StringName(str(d.get("mode", "")))
	map_id = str(d.get("map_id", ""))
	caps_profile = StringName(str(d.get("caps_profile", "standard")))
	adjutant_policy = StringName(str(d.get("adjutant_policy", "off")))
	bot_tier = StringName(str(d.get("bot_tier", "")))
	core_exposure_s = _timer(d.get("core_exposure_s"))
	hard_end_s = _timer(d.get("hard_end_s"))
	for key: String in _FLOAT_KEYS:
		if d.get(key) is float or d.get(key) is int:
			set(key, float(str(d[key])))
	for key: String in _INT_KEYS:
		if d.get(key) is float or d.get(key) is int:
			set(key, _int(d[key]))
	for key: String in _BOOL_KEYS:
		if d.get(key) is bool:
			set(key, d[key])
	for v: Variant in _array(d.get("slots")):
		var _a: bool = slots.push_back(_int(v))
	for v: Variant in _array(d.get("players")):
		if not v is Dictionary:
			continue
		var p: Dictionary = v
		if str(p.get("role", "player")) != "player":
			continue
		add_player(_int(p.get("slot", -1)), _int(p.get("team", -1)),
				_int(p.get("doctrine", DOCTRINE_PICK_IN_LOBBY)), str(p.get("display_name", "")),
				str(p.get("user_id", "")))
		player_adjutant[player_adjutant.size() - 1] = str(p.get("adjutant", "off"))


# Modes whose doctrines come per slot from the setup or the mission have no window.
static func _pick_window(m: ModeDef, content: ContentSet) -> float:
	return 0.0 if m.doctrine_pick == &"per_slot" or m.doctrine_pick == LobbyPhase.MISSION else content.match_rules.doctrine_pick_s


static func _max_rank(m: ModeDef) -> int:
	var best: int = 0
	for a: String in m.adjutant:
		best = maxi(best, ADJUTANT_RANKS.find(a))
	return best


static func _timer(v: Variant) -> float:
	return float(str(v)) if v is float or v is int else -1.0


static func _int(v: Variant) -> int:
	return roundi(float(str(v))) if v is float or v is int else -1


static func _array(v: Variant) -> Array:
	if v is Array:
		var a: Array = v
		return a
	return []
