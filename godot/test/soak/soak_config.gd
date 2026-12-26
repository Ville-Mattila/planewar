class_name SoakConfig
extends RefCounted
## TA-34 / GD-24: one soak configuration (`test/soak/configs/*.json`): the match the soak plays and its guards. KEYS
## are required; OPTIONAL ones serve the 02 s18.1 balance configs (SOAK-A..F). TA-22 adds its own files here.

const KEYS: PackedStringArray = ["_doc", "name", "map", "mode", "caps_profile", "seed", "minutes", "difficulty",
	"doctrines", "slots", "teams", "ai_offline", "stall_tick_ms", "stop"]
const OPTIONAL: PackedStringArray = ["maps", "matches", "ladder", "commands_until_s", "commander_only"]
const DOCTRINE_MODES: PackedStringArray = ["random", "matrix"]
const STOPS: PackedStringArray = ["minutes", "match_end"]

var name: String = ""
var map_id: StringName = &""
var mode: StringName = &""
var caps_profile: StringName = &""
var seed_value: int = 0
var minutes: int = 0
var difficulty: StringName = &""
var doctrines: Array[StringName] = []
var slots: PackedInt32Array = PackedInt32Array()
var teams: PackedInt32Array = PackedInt32Array()
var ai_offline: bool = false
var stall_tick_ms: int = 0
var stop: String = ""   ## "minutes": play `minutes`; "match_end": end with the first match, which must come within `minutes`
var maps: Array[StringName] = []   ## cycled per match; empty: `map_id` only
var matches: int = 0               ## > 0: that many matches, each at most `minutes`; 0: one run of `minutes` sim-minutes
var nightly_matches: int = 0       ## `matches` as written (a CLI --count override leaves this)
var ladder: Array[PackedStringArray] = []   ## rungs [tier of team A, tier of team B], cycled; sides swap every round
var commands_until_s: int = 0      ## > 0: the bots issue no command after this match time (SOAK-F)
var commander_only: bool = false   ## BAL-34: a bot that possesses a unit fails the run
var doctrine_mode: String = ""     ## "": `doctrines` cycled per slot; "random" (seeded); "matrix" (3 x 3 per team)
var error: String = ""   ## empty when the file is valid


static func load_file(path: String) -> SoakConfig:
	var c: SoakConfig = SoakConfig.new()
	if not FileAccess.file_exists(path):
		c.error = "%s: no such config" % path
		return c
	var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not v is Dictionary:
		c.error = "%s: not a JSON object" % path
		return c
	var d: Dictionary = v
	c.read(d)
	if c.error != "":
		c.error = "%s: %s" % [path, c.error]
	return c


## Fills this config from `d`; `error` names the first missing, unknown or out-of-range key.
func read(d: Dictionary) -> void:
	for k: String in KEYS:
		if not d.has(k):
			error = "key '%s' is missing" % k
			return
	for k: Variant in d:
		if not KEYS.has(str(k)) and not OPTIONAL.has(str(k)):
			error = "unknown key '%s'" % str(k)
			return
	name = str(d["name"])
	map_id = StringName(str(d["map"]))
	mode = StringName(str(d["mode"]))
	caps_profile = StringName(str(d["caps_profile"]))
	difficulty = StringName(str(d["difficulty"]))
	seed_value = _int(d["seed"])
	minutes = _int(d["minutes"])
	stall_tick_ms = _int(d["stall_tick_ms"])
	ai_offline = d["ai_offline"] == true
	stop = str(d["stop"])
	if d["doctrines"] is String:
		doctrine_mode = str(d["doctrines"])
	else:
		for e: Variant in _list(d["doctrines"]):
			doctrines.append(StringName(str(e)))
	for e: Variant in _list(d.get("maps", [])):
		maps.append(StringName(str(e)))
	matches = _int(d.get("matches", 0))
	nightly_matches = matches
	commands_until_s = _int(d.get("commands_until_s", 0))
	commander_only = d.get("commander_only", false) == true
	for e: Variant in _list(d.get("ladder", [])):
		var rung: PackedStringArray = PackedStringArray()
		for tier: Variant in _list(e):
			var _r: bool = rung.push_back(str(tier))
		ladder.append(rung)
	for e: Variant in _list(d["slots"]):
		var _a: bool = slots.push_back(_int(e))
	for e: Variant in _list(d["teams"]):
		var _b: bool = teams.push_back(_int(e))
	if slots.is_empty() or slots.size() != teams.size() or (doctrines.is_empty() and doctrine_mode == ""):
		error = "slots, teams and doctrines must be non-empty, one team per slot"
	elif doctrine_mode != "" and not DOCTRINE_MODES.has(doctrine_mode):
		error = "doctrines must be an array or one of %s" % str(DOCTRINE_MODES)
	elif not _ladder_ok():
		error = "every ladder rung needs two tiers and the match exactly two teams"
	elif minutes < 1 or stall_tick_ms < 1:
		error = "minutes and stall_tick_ms must be positive"
	elif not STOPS.has(stop):
		error = "stop must be one of %s" % str(STOPS)


## The offline match record of one bot-only match on this config with `match_seed`; `index` picks the map, the ladder
## rung and the matrix cell.
func setup(match_seed: int, index: int = 0) -> MatchSetup:
	var m: MatchSetup = MatchSetup.new()
	m.map_id = map_id if maps.is_empty() else maps[index % maps.size()]
	m.mode = mode
	m.caps_profile = caps_profile
	m.seed_value = match_seed
	m.local_slot = -1
	var dice: Rng = Rng.new(match_seed).fork(&"soak_doctrine")
	var sides: PackedInt32Array = _sides()
	for k: int in slots.size():
		var side: int = sides.find(teams[k])
		var _s: MatchSetup = m.add(MatchSlot.make(slots[k], teams[k], _doctrine(k, side, index, dice),
			PlayerTable.KIND_BOT, _tier(side, index)))
	return m


## Every difficulty tier this config can schedule.
func tiers() -> Array[StringName]:
	var out: Array[StringName] = [difficulty]
	for rung: PackedStringArray in ladder:
		for t: String in rung:
			out.append(StringName(t))
	return out


func _sides() -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for t: int in teams:
		if not out.has(t):
			var _a: bool = out.push_back(t)
	return out


func _ladder_ok() -> bool:
	for rung: PackedStringArray in ladder:
		if rung.size() != 2 or _sides().size() != 2:
			return false
	return true


func _doctrine(k: int, side: int, index: int, dice: Rng) -> StringName:
	var all: Array[StringName] = [&"vanguard", &"bulwark", &"foundry"]
	if doctrine_mode == "random":
		return all[dice.range_i(0, all.size() - 1)]
	if doctrine_mode == "matrix":
		var cell: int = index % (all.size() * all.size())
		return all[cell % all.size() if side == 0 else floori(float(cell) / float(all.size()))]
	return doctrines[k % doctrines.size()]


func _tier(side: int, index: int) -> StringName:
	if ladder.is_empty():
		return difficulty
	var rung: PackedStringArray = ladder[index % ladder.size()]
	var swapped: int = floori(float(index) / float(ladder.size())) % 2
	return StringName(rung[(side + swapped) % 2])


static func _int(v: Variant) -> int:
	if v is float:
		var f: float = v
		return roundi(f)
	if v is int:
		var i: int = v
		return i
	return 0


static func _list(v: Variant) -> Array:
	if v is Array:
		var a: Array = v
		return a
	return []
