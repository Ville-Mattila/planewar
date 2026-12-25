class_name MissionEntities extends RefCounted
## The checks of a mission's `entities` and `rules.start_kit` (02 s16.3, R0 B.41 A-195, A-200; GD-64) that a `MissionDef` can
## make alone, without the defs or the map: shape, numbers, tags, timing, what `dock` and `after` name, a Core per slot.
## `tools/validate_content.py` adds the cross-file ones (def and feature ids, ship <=> `alt_m` xor `dock`, script tags).
## Every finding is appended to `MissionDef.errors` under that class's codes. Static, no state.

const KEYS: PackedStringArray = ["_doc", "tag", "def", "slot", "place", "at_s", "after", "delay_s", "respawn_s"]
const PLACE_KEYS: PackedStringArray = ["lat", "lon", "feature", "slot", "dock", "bearing_deg", "distance_m", "facing_deg", "alt_m"]
const SPAWN_KEYS: PackedStringArray = ["slot", "at_s", "after", "delay_s", "respawn_s"]   ## keys a place-only entry may not carry
const KIT_DOCKS: PackedStringArray = ["core", "shipyard"]   ## the start-kit structures with a pad that `dock` may name by def id
const DOCK_TAG: String = "tag:"
const CORE: String = "core"
const TAG_PATTERN: String = "^[a-z][a-z0-9_]*$"


static func check(m: MissionDef) -> void:
	_check_rules(m)
	var tag_re: RegEx = RegEx.create_from_string(TAG_PATTERN)
	var tags: Dictionary = {}                  # tag -> index of its entry
	for i: int in m.entities.size():
		if typeof(m.entities[i]) != TYPE_DICTIONARY:
			m.errors.append("%s: entities[%d] is not an object" % [MissionDef.ERR_SHAPE, i])
			continue
		var e: Dictionary = m.entities[i]
		var tag: String = str(e.get("tag", ""))
		if e.has("tag") and tag_re.search(tag) == null:
			_bad(m, i, "tag '%s' is not lower-case words" % tag)
		if tags.has(tag):
			m.errors.append("%s: entities[%d] repeats tag '%s'" % [MissionDef.ERR_DUPLICATE, i, tag])
		_check_entry(m, i, e, tags)
		if not tag.is_empty():
			tags[tag] = i
	_check_cores(m)


## `rules.start_kit` null or a list of slots on teams; `start_ore` / `start_ice` whole and not negative (A-200: JSON gives every
## number as a float, so the test is on the value).
static func _check_rules(m: MissionDef) -> void:
	for key: String in ["start_ore", "start_ice"]:
		if m.rules.has(key) and not is_whole(m.rules[key]):
			m.errors.append("%s: rules.%s must be a whole number >= 0, got %s" % [MissionDef.ERR_PARAM, key, str(m.rules[key])])
	var kit: Variant = m.rules.get("start_kit")
	if kit == null:
		return
	if typeof(kit) != TYPE_ARRAY:
		m.errors.append("%s: rules.start_kit must be null or a list of slots" % MissionDef.ERR_PARAM)
		return
	var slots: PackedInt32Array = m.team_slots()
	var seen: Dictionary = {}
	var list: Array = kit
	for s: Variant in list:
		if not is_whole(s) or not slots.has(roundi(Def.num(s))) or seen.has(roundi(Def.num(s))):
			m.errors.append("%s: rules.start_kit entry %s is not a slot on teams, once each" % [MissionDef.ERR_PARAM, str(s)])
		seen[roundi(Def.num(s))] = true


static func _check_entry(m: MissionDef, i: int, e: Dictionary, tags: Dictionary) -> void:
	for k: Variant in e:
		if not KEYS.has(str(k)):
			_bad(m, i, "unknown key '%s'" % str(k))
	var spawns: bool = e.has("def")
	if spawns and (typeof(e["def"]) != TYPE_STRING or str(e["def"]).is_empty()):
		_bad(m, i, "def must be a def id")
	if spawns and not (is_whole(e.get("slot")) and m.team_slots().has(roundi(Def.num(e.get("slot"))))):
		_bad(m, i, "slot %s is on no team" % str(e.get("slot")))
	if not spawns:
		if not e.has("tag"):
			_bad(m, i, "an entry without def needs a tag")
		for k: String in SPAWN_KEYS:
			if e.has(k):
				_bad(m, i, "an entry without def has no '%s'" % k)
	for k: String in ["at_s", "delay_s", "respawn_s"]:
		if e.has(k) and not (_is_number(e[k]) and Def.num(e[k]) >= 0.0):
			_bad(m, i, "%s must be a number >= 0" % k)
	if e.has("at_s") and e.has("after"):
		_bad(m, i, "at_s and after exclude each other")
	if e.has("delay_s") and not e.has("after"):
		_bad(m, i, "delay_s needs after")
	if e.has("after") and not m.has_objective(str(e["after"])):
		_bad(m, i, "after names no objective: '%s'" % str(e["after"]))
	if typeof(e.get("place")) != TYPE_DICTIONARY:
		_bad(m, i, "place is missing")
		return
	var place: Dictionary = e["place"]
	_check_place(m, i, e, place, tags)


static func _check_place(m: MissionDef, i: int, e: Dictionary, p: Dictionary, tags: Dictionary) -> void:
	for k: Variant in p:
		if not PLACE_KEYS.has(str(k)):
			_bad(m, i, "unknown place key '%s'" % str(k))
	for k: String in ["lat", "lon", "bearing_deg", "distance_m", "facing_deg", "alt_m"]:
		if p.has(k) and not _is_number(p[k]):
			_bad(m, i, "place.%s must be a number" % k)
	var anchors: int = 0
	for k: String in ["lat", "feature", "slot", "dock"]:
		anchors += 1 if p.has(k) else 0
	if anchors != 1 or p.has("lat") != p.has("lon"):
		_bad(m, i, "place needs exactly one anchor: lat + lon, feature, slot or dock")
	if absf(Def.num(p.get("lat", 0.0))) > 90.0:
		_bad(m, i, "place.lat is outside -90..90")
	if p.has("slot") and not is_whole(p["slot"]):
		_bad(m, i, "place.slot must be a start slot")
	if p.has("bearing_deg") != p.has("distance_m") or Def.num(p.get("distance_m", 0.0)) < 0.0:
		_bad(m, i, "bearing_deg and distance_m (>= 0) go together")
	var alt: float = Def.num(p.get("alt_m", 0.0))
	if p.has("alt_m") and (alt < 0.0 or (alt == 0.0 and e.has("def"))):
		_bad(m, i, "place.alt_m must be > 0 (>= 0 on a place-only entry)")
	if p.has("dock"):
		_check_dock(m, i, e, p, tags)


## `dock`: "tag:<tag>" of an earlier entry that is placed no later and stands on the owner's team, or a kit structure of a slot
## that gets the kit. A docked ship has no offset, facing or altitude of its own.
static func _check_dock(m: MissionDef, i: int, e: Dictionary, p: Dictionary, tags: Dictionary) -> void:
	var dock: String = str(p["dock"])
	if not e.has("def"):
		_bad(m, i, "a place-only entry has no dock")
	if p.has("bearing_deg") or p.has("distance_m") or p.has("facing_deg") or p.has("alt_m"):
		_bad(m, i, "a docked ship takes no offset, facing_deg or alt_m")
	var slot: int = roundi(Def.num(e.get("slot")))
	if not dock.begins_with(DOCK_TAG):
		if not KIT_DOCKS.has(dock) or not m.kit_slots().has(slot):
			_bad(m, i, "dock '%s' is neither tag:<tag> nor core / shipyard of a slot in start_kit" % dock)
		return
	var tag: String = dock.trim_prefix(DOCK_TAG)
	if not tags.has(tag):
		_bad(m, i, "dock names no earlier entry: '%s'" % dock)
		return
	var at: int = tags[tag]
	var pad: Dictionary = m.entities[at]
	var stand: Dictionary = {}
	if typeof(pad.get("place")) == TYPE_DICTIONARY:
		stand = pad["place"]
	if not pad.has("def") or stand.has("dock") or stand.has("alt_m"):
		_bad(m, i, "dock '%s' is not a structure" % dock)
	elif m.team_of(roundi(Def.num(pad.get("slot")))) != m.team_of(slot):
		_bad(m, i, "dock '%s' belongs to another team" % dock)
	if is_timed(pad) and not is_timed(e):
		_bad(m, i, "dock '%s' is placed later than the ship" % dock)


## Every slot on `teams` has exactly one Core, before tick 1: from the kit or from an untimed entry (A-195 (5); a side with
## two Cores is two slots on one team).
static func _check_cores(m: MissionDef) -> void:
	var have: PackedInt32Array = m.kit_slots()
	for v: Variant in m.entities:
		if typeof(v) != TYPE_DICTIONARY:
			continue
		var e: Dictionary = v
		if str(e.get("def", "")) == CORE:
			var _a: bool = have.push_back(roundi(Def.num(e.get("slot"))))
			if is_timed(e):
				m.errors.append("%s: a Core is placed before the first tick (no at_s, no after)" % MissionDef.ERR_PARAM)
	for s: int in m.team_slots():
		if have.count(s) != 1:
			m.errors.append("%s: slot %d has %d Cores, not 1 (start_kit and entities)" % [MissionDef.ERR_PARAM, s, have.count(s)])


## True when `e` is not placed before the first tick.
static func is_timed(e: Dictionary) -> bool:
	return e.has("at_s") or e.has("after")


## A number with a whole value >= 0 (`JSON` parses every number as a float).
static func is_whole(v: Variant) -> bool:
	return _is_number(v) and Def.num(v) >= 0.0 and Def.num(v) == floorf(Def.num(v)) and Def.num(v) < INF


static func _is_number(v: Variant) -> bool:
	return typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT


static func _bad(m: MissionDef, i: int, why: String) -> void:
	m.errors.append("%s: entities[%d] %s" % [MissionDef.ERR_PARAM, i, why])
