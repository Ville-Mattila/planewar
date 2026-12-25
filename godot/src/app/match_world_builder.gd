class_name MatchWorldBuilder extends RefCounted
## Builds the offline world of a MatchSetup (UX-39, R0 C2-23): SimWorld.load_map, add_player per slot, spawn_start_kit at
## the map's `start_slots` direction (the Refinery toward the slot's own `ore_field` node), the map's Cold Trap cells marked
## in the build grid, and the shipped AiDriver (`AiSession.make`). Static, no state but `last_error`.

const MAPS_ROOT: String = "res://content/maps/"
const FEATURES_FILE: String = "/features.json"

static var last_error: String = ""


static func map_dir(setup: MatchSetup) -> String:
	return MAPS_ROOT + String(setup.map_id)


## The rules of `setup.mode` on `content` (the mode's own caps profile unless the setup names one).
static func rules_for(setup: MatchSetup, content: ContentSet) -> MatchRules:
	var mode_def: ModeDef = null
	for m: ModeDef in content.modes:
		if m.id == setup.mode:
			mode_def = m
	var r: MatchRules = MatchRules.from_defs(mode_def, content.match_rules, content.rules, setup.caps_profile)
	r.sun_period_s = setup.sun_period_s   # UX-69: the setup's moving sun (0 = fixed)
	r.sun_phase_deg = setup.sun_phase_deg
	return r


## A world with every slot's player and start kit, no AI hook yet; null (reason in `last_error`) on any failure.
## `debug_commands` turns on DEBUG_SPAWN / DEBUG_SET for the world (tests and dev builds only, rules.json default false).
## `mission` (GD-64): its rule fields replace the setup's and only the slots of `rules.start_kit` get the kit; `MissionSpawner` places the rest.
## One with `errors` builds no world.
static func build_world(setup: MatchSetup, content: ContentSet, debug_commands: bool = false, mission: MissionDef = null) -> SimWorld:
	last_error = ""
	if mission != null and not mission.is_valid():
		return _fail(mission.errors[0])
	if setup.slots.is_empty():
		return _fail("setup has no slots")
	var feat: Dictionary = map_features(setup)
	if feat.is_empty():
		return _fail("map %s has no readable features.json" % setup.map_id)
	var w: SimWorld = SimWorld.new(content)
	var map: MapDef = _map_def(setup, content)
	var rules: MatchRules = rules_for(setup, content)
	rules.debug_commands = rules.debug_commands or debug_commands
	if mission != null:
		MissionSpawner.copy_rules(mission, rules)
	var res: Result = w.load_map(map, setup.seed_value, rules)
	if not res.ok:
		return _fail(res.message)
	for s: MatchSlot in setup.slots:
		w.add_player(s.slot, s.team, s.doctrine, s.kind)
	for s: MatchSlot in setup.slots:
		if mission != null and not mission.kit_slots().has(s.slot):
			continue
		var start: Dictionary = _start_slot(feat, s.slot)
		if start.is_empty():
			return _fail("map %s has no start slot %d" % [setup.map_id, s.slot])
		if not w.spawn_start_kit(s.slot, _dir(start.get("dir", [])), _toward(feat, s.slot)):
			return _fail("start kit of slot %d does not fit" % s.slot)
	return w


## The shipped driver for `w` (AI-58) with every bot slot's tier scheduled through `session_add_bot`'s caller; the
## kit units spawned before the hook are handed over with the SPAWN events `w` holds (the hook protocol of A-71).
static func make_driver(setup: MatchSetup, content: ContentSet, w: SimWorld) -> AiDriver:
	var d: AiDriver = AiSession.make(content, w.terrain(), map_dir(setup), Rng.new(setup.seed_value), setup.teams())
	if d == null:
		last_error = "AiSession.make: %s" % AiSession.last_error
	return d


## Hands the SPAWN events of the start kits (drained here) to `d`, so its brains own the pre-hook units.
static func register_kit_units(w: SimWorld, d: AiDriver) -> void:
	for e: SimEvent in w.drain_events():
		if e.kind == SimEvent.Kind.SPAWN:
			d.on_event(e)


static func _fail(why: String) -> SimWorld:
	last_error = why
	return null


static func _map_def(setup: MatchSetup, content: ContentSet) -> MapDef:
	for m: MapDef in content.maps:
		if m.id == setup.map_id:
			return m
	var d: MapDef = MapDef.new()
	d.id = setup.map_id
	return d


## The baked `features.json` of `setup`'s map as parsed; empty when unreadable.
static func map_features(setup: MatchSetup) -> Dictionary:
	return _features(map_dir(setup))


static func _features(dir: String) -> Dictionary:
	if not FileAccess.file_exists(dir + FEATURES_FILE):
		return {}
	return _dict(JSON.parse_string(FileAccess.get_file_as_string(dir + FEATURES_FILE)))


static func _dict(v: Variant) -> Dictionary:
	if v is Dictionary:
		var d: Dictionary = v
		return d
	return {}


static func _list(v: Variant) -> Array:
	if v is Array:
		var a: Array = v
		return a
	return []


static func _start_slot(feat: Dictionary, slot: int) -> Dictionary:
	for e: Variant in _list(feat.get("start_slots", [])):
		var d: Dictionary = _dict(e)
		var n: int = d.get("slot", -1)
		if n == slot:
			return d
	return {}


## The slot's own Ore Field node (Home Field A); ZERO when none (the Harvester then stands past the Refinery).
static func _toward(feat: Dictionary, slot: int) -> Vector3:
	for e: Variant in _list(feat.get("nodes", [])):
		var n: Dictionary = _dict(e)
		var owner: int = n.get("slot", -1)
		if n.get("kind", "") == "ore_field" and owner == slot:
			return _dir(n.get("dir", []))
	return Vector3.ZERO


static func _dir(a: Variant) -> Vector3:
	var l: Array = _list(a)
	if l.size() < 3:
		return Vector3.ZERO
	var x: float = l[0]
	var y: float = l[1]
	var z: float = l[2]
	return Vector3(x, y, z).normalized()
