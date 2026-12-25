class_name SoakConfig
extends RefCounted
## TA-34: one soak configuration (`test/soak/configs/*.json`): the match the soak plays and its guards. TA-22 and
## GD-24 add their own files here.

const KEYS: PackedStringArray = ["_doc", "name", "map", "mode", "caps_profile", "seed", "minutes", "difficulty",
	"doctrines", "slots", "teams", "ai_offline", "stall_tick_ms", "stop"]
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
		if not KEYS.has(str(k)):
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
	for e: Variant in _list(d["doctrines"]):
		doctrines.append(StringName(str(e)))
	for e: Variant in _list(d["slots"]):
		var _a: bool = slots.push_back(_int(e))
	for e: Variant in _list(d["teams"]):
		var _b: bool = teams.push_back(_int(e))
	if slots.is_empty() or slots.size() != teams.size() or doctrines.is_empty():
		error = "slots, teams and doctrines must be non-empty, one team per slot"
	elif minutes < 1 or stall_tick_ms < 1:
		error = "minutes and stall_tick_ms must be positive"
	elif not STOPS.has(stop):
		error = "stop must be one of %s" % str(STOPS)


## The offline match record of one bot-only match on this config with `match_seed`.
func setup(match_seed: int) -> MatchSetup:
	var m: MatchSetup = MatchSetup.new()
	m.map_id = map_id
	m.mode = mode
	m.caps_profile = caps_profile
	m.seed_value = match_seed
	m.local_slot = -1
	for k: int in slots.size():
		var _s: MatchSetup = m.add(MatchSlot.make(slots[k], teams[k], doctrines[k % doctrines.size()],
			PlayerTable.KIND_BOT, difficulty))
	return m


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
