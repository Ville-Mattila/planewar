class_name AiSession extends RefCounted
## AI-58: assembles the shipped `AiDriver` from content alone (05 s1.3, s7.3, s7.8). `make` builds the class table, every
## class brain and its overlay from `autopilots.json` (the def's `autopilot` id picks the brain, the Hauler's included since AI-15),
## the per-team `TeamIntel` (`bot_profiles.json` `threat` + `perception.team`), the
## map terrain and the `CommanderBrain` on the compiled `build_orders.json` books and the `opening_book` block, with its
## `MilitaryManager` on the `military` block (AI-27) and its `EconomyManager` on the `economy` block (AI-25; fixed sun:
## the caller sets a moving one with `EconomyManager.set_sun`). Reads
## nothing under `res://test`. The caller hooks it (`SimWorld.set_ai_hook`), registers units spawned before the hook and
## `schedule_bot`s the bot slots; a restore calls `make` again before `SimWorld.deserialize` (S4 session configuration).

const BOT_CLASS: int = 15   ## the Commander brain's class index (the unit classes stay below it, AiClassTable)

static var last_error: String = ""
static var _ring2_m: float = -1.0

const _MAPS_FEATURES: String = "/features.json"


## `map_dir`: the map's content directory (holds `features.json`); `teams`: the teams whose perception and threat map the
## driver keeps. Null when a required block, a def's autopilot or the map's features.json is missing or malformed, or a
## book does not compile; `last_error` then holds the reason (sim_ai cannot log; the caller does).
static func make(content: ContentSet, terrain: Terrain, map_dir: String, rng: Rng, teams: PackedInt32Array) -> AiDriver:
	last_error = ""
	var dir: String = map_dir.trim_suffix("/")
	var d: AiDriver = AiDriver.new(rng)
	var table: PackedByteArray = AiClassTable.from_content(content)
	d.set_class_table(table)
	d.set_terrain(terrain)
	var fields: OreFields = OreFields.new()
	var _n: int = fields.load_map_dir(dir)
	for sd: ShipDef in content.ships:
		if not _ship_class(d, content, table, sd, terrain):
			return null
	for gd: GroundUnitDef in content.ground_units:
		if not _ground_class(d, content, table, gd, terrain, fields):
			return null
	if not _tower_class(d, content):
		return null
	if not _intel(d, content, teams):
		return null
	return d if _commander(d, content, dir) else null


## `Spatial.ring2_m`: the neighbour query's ring-path limit the brains clamp their separation query to.
static func _ring2() -> float:
	if _ring2_m < 0.0:
		_ring2_m = Spatial.new(EntityStore.new(), ProjectileStore.new(16)).ring2_m
	return _ring2_m


static func _def_of(c: ContentSet, id: StringName) -> int:
	var v: int = c.entity_index.get(id, -1)
	return v


## Records `why` in `last_error`; always false (the failing `return` of a build step).
static func _fail(why: String) -> bool:
	last_error = why
	return false


static func _dict(v: Variant) -> Dictionary:
	var d: Dictionary = v if v is Dictionary else {}
	return d


static func _block(c: ContentSet, name: String) -> Dictionary:
	return _dict(c.bot_blocks.get(name))


static func _ap(content: ContentSet, id: StringName) -> Dictionary:
	return BridgeParams.autopilot_raw(content, id)


static func _ship_class(d: AiDriver, c: ContentSet, table: PackedByteArray, sd: ShipDef, t: Terrain) -> bool:
	var cls: int = AiClassTable.class_of(table, _def_of(c, sd.id))
	var ap: Dictionary = _ap(c, sd.autopilot)
	if cls == AiClassTable.NONE:
		return true
	if ap.is_empty():
		return _fail("ship %s: autopilot %s is absent from autopilots.json" % [sd.id, sd.autopilot])
	var ring2: float = _ring2()
	var b: AiBrain = null
	match sd.autopilot:
		&"ap_dart":
			b = DartBrain.from_content(c, ap, sd, t, ring2)
		&"ap_lancer":
			b = LancerBrain.create(c, ap, sd, t, ring2)
		&"ap_bomber":
			b = BomberBrain.create(c, ap, sd, t, ring2)
		&"ap_scout":
			b = ScoutBrain.create(c, ap, sd, t, ring2)
		&"ap_hauler":
			b = HaulerBrain.create(c, ap, sd, t, ring2)
		_:
			return true
	var op: OverlayParams = OverlayParams.for_ship(ap, sd, c.rules, c.rules.tick_hz, c.flight_common)
	if b == null or op == null:
		return _fail("ship %s: brain or overlay of %s does not build (a key is missing)" % [sd.id, sd.autopilot])
	d.set_brain(cls, b)
	d.set_overlay_params(cls, op)
	return true


static func _ground_class(d: AiDriver, c: ContentSet, table: PackedByteArray, gd: GroundUnitDef, t: Terrain, fields: OreFields) -> bool:
	var cls: int = AiClassTable.class_of(table, _def_of(c, gd.id))
	var ap: Dictionary = _ap(c, gd.autopilot)
	if cls == AiClassTable.NONE:
		return true
	if ap.is_empty():
		return _fail("ground unit %s: autopilot %s is absent from autopilots.json" % [gd.id, gd.autopilot])
	var b: AiBrain = null
	match gd.autopilot:
		&"ap_harvester":
			var hb: HarvesterBrain = HarvesterBrain.create(c, ap, gd)
			if hb != null:
				hb.bind_fields(fields)
			b = hb
		&"ap_crawler":
			b = CrawlerBrain.create(c, ap, gd, t)
		_:
			return true
	if b == null:
		return _fail("ground unit %s: brain of %s does not build (a key is missing)" % [gd.id, gd.autopilot])
	d.set_brain(cls, b)
	d.set_overlay_params(cls, OverlayParams.for_ground(ap, c.rules, c.rules.tick_hz))   # null: that autopilot def has no safety_min_hold_s, no overlay (as the AI-18 kit)
	return true


static func _tower_class(d: AiDriver, c: ContentSet) -> bool:
	var cls: int = AiClassTable.tower_class(c)
	if cls == AiClassTable.NONE:
		return true
	var b: TowerBrain = TowerBrain.create(c, _ap(c, &"ap_tower"))
	if b == null:
		return _fail("tower brain does not build (ap_tower missing or a key / weapon def is missing)")
	d.set_brain(cls, b)
	return true


static func _intel(d: AiDriver, c: ContentSet, teams: PackedInt32Array) -> bool:
	var threat: Dictionary = _block(c, "threat")
	var perc: Dictionary = _block(c, "perception")
	var team_row: Dictionary = _dict(perc.get("team"))
	if threat.is_empty():
		return _fail("bot_profiles.json: block `threat` is missing")
	if team_row.is_empty():
		return _fail("bot_profiles.json: `perception.team` is missing")
	var tp: ThreatParams = ThreatParams.from_content(c, threat, c.rules.tick_hz)
	var prof: PerceptionParams = PerceptionParams.from_dict(team_row, c.rules.tick_hz)
	if tp == null or prof == null:
		return _fail("bot_profiles.json: `threat` or `perception.team` lacks a key")
	var intel: TeamIntel = TeamIntel.new(tp, prof, c.rules.tick_hz)
	for t: int in teams:
		intel.track(t, true)
	d.set_intel(intel)
	return true


static func _commander(d: AiDriver, c: ContentSet, dir: String) -> bool:
	var bp: BookParams = BookParams.from_dict(_block(c, "opening_book"))
	var feats: Dictionary = _dict(JSON.parse_string(FileAccess.get_file_as_string(dir + _MAPS_FEATURES)))
	if bp == null:
		return _fail("bot_profiles.json: block `opening_book` is missing or lacks a BookParams key")
	if feats.is_empty():
		return _fail("%s%s is missing or not a JSON object" % [dir, _MAPS_FEATURES])
	var sites: MapSites = MapSites.from_features(feats)
	if sites == null:
		return _fail("%s%s has no start_slots" % [dir, _MAPS_FEATURES])
	var books: Array[OpeningBook] = []
	var route: ScriptRoute = ScriptRoute.from_rules(c.order_rules.raw if c.order_rules != null else {})
	if route == null:
		return _fail("order_rules.json lacks a positive arrival_radius_ship_m / arrival_radius_ground_m")
	var director: ScriptedDirector = ScriptedDirector.new(bp, sites, c.rules.tick_hz, route)
	for bo: BuildOrderDef in c.build_orders:
		var errs: Array[String] = []
		var ob: OpeningBook = OpeningBook.compile(bo.raw, c, errs)
		if ob == null:
			return _fail("build_orders.json book %s does not compile: %s" % [bo.id, str(errs)])
		if ob.scripted:
			director.add_script(ob)   # AI-34: scripts are never drawn as a doctrine's book
		else:
			books.append(ob)
	var mp: MilitaryParams = MilitaryParams.from_dict(_block(c, "military"), c, c.rules.tick_hz)
	if mp == null:
		return _fail("bot_profiles.json: block `military` is missing, lacks a MilitaryParams key or names an unknown def")
	var ep: EconomyParams = EconomyParams.from_dict(_block(c, "economy"), c, c.rules.tick_hz)
	if ep == null:
		return _fail("bot_profiles.json: block `economy` is missing, lacks an EconomyParams key or names an unknown def")
	var cb: CommanderBrain = CommanderBrain.new(c, bp, sites, c.rules.tick_hz)
	cb.set_books(books)
	cb.director = director
	cb.set_military(MilitaryManager.new(mp, sites, bp.lock_s, c.rules.tick_hz, c.entity_index))
	var pp: ProductionParams = ProductionParams.from_content(c)
	if pp == null:
		return _fail("bot_profiles.json: a tier row is missing or its `rosters` name a class that is not a ship or ground unit")
	var em: EconomyManager = EconomyManager.new(ep, c, sites, cb.planner(), bp, c.rules.tick_hz)
	em.set_production(ProductionManager.new(pp, ep.roster_queue_max, ep.reject_cool_ticks))
	cb.set_economy(em)
	var gp: GovernorParams = GovernorParams.from_content(c, bp)
	if gp == null:
		return _fail("bot_profiles.json: a tier row lacks max_commands_per_min / max_commands_per_think, or opening_book.dedupe_s is not positive")
	cb.set_governor(CommandGovernor.new(gp))
	d.bind_profiles(c)
	d.set_brain(BOT_CLASS, cb, true)
	var ap: AdjutantParams = AdjutantParams.from_content(c, bp)
	if ap != null:   # AI-29: the Adjutant / caretaker on the `adjutant_*` rows (none: no Adjutant)
		var own: EconomyParams = EconomyParams.from_dict(_block(c, "economy"), c, c.rules.tick_hz)
		d.set_adjutant_runner(Adjutant.new(ap, c, sites, bp, own, mp, em))
	return true
