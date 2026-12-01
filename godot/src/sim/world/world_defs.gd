class_name WorldDefs extends RefCounted
## The injected content of one `SimWorld` (no autoload in the sim): the `ContentSet`, one `ResolvedDefs` per player
## slot (02 s7 doctrine, resolved once at `add_player`, never mutated) and the flat per-def tables the hot loops
## index (03 s3.5 `resolved`). Owner u8 255 (neutral) reads the base defs (doctrine "").

const NEUTRAL: int = PlayerTable.SLOTS
const DEFAULT_VISION_HZ: int = 10   ## 03 s3.7; used only when a hand-built RulesDef lacks the field (the shipped rules.json requires it)

var content: ContentSet
var rules: RulesDef
var common: FlightCommonDef
var ground_common: GroundCommonDef
var economy: EconomyDef
var base: ResolvedDefs
var projectile_radius: PackedFloat32Array = PackedFloat32Array()   ## by ProjectileStore.projectile_def (local index)
var pad_radius_by_def: PackedFloat32Array = PackedFloat32Array()   ## by EntityStore.def_id; 0 = no pad
var height_by_def: PackedFloat32Array = PackedFloat32Array()         ## by EntityStore.def_id: structures.height_m, 0 for a non-structure (R0 B.21 A-110, GD-42)
var launch_pad_by_def: PackedByteArray = PackedByteArray()          ## by EntityStore.def_id: 1 = structures.launch_pad (A-19, A-87)
var open_pad_by_def: PackedByteArray = PackedByteArray()            ## by EntityStore.def_id: 1 = structures.capture_s > 0, an open pad a capturer may land on (R0 B.30 A-146, A-148)
var capture_s_by_def: PackedFloat32Array = PackedFloat32Array()      ## by EntityStore.def_id: structures.capture_s, 0 = not capturable (A-148)
var contest_radius_by_def: PackedFloat32Array = PackedFloat32Array() ## by EntityStore.def_id: structures.contest_radius_m (A-148)
var capturer_by_def: PackedByteArray = PackedByteArray()             ## by EntityStore.def_id: 1 = ships.captures (the Hauler; A-146, A-148)
var bomb_mult_by_def: PackedFloat32Array = PackedFloat32Array()    ## by EntityStore.def_id: structures.structure_bomb_mult (absent = 1.0), A-66
var fuse_delay_s: PackedFloat32Array = PackedFloat32Array()        ## by projectile local index: projectiles.fuse_delay_s (absent = 0), A-66
var unsupplied_rate_mult: float = 1.0                              ## economy.unsupplied_rate_mult (02 s5.4), A-66; 1.0 when the set has none
var vision_hz: int = DEFAULT_VISION_HZ                             ## rules.vision_hz (03 s3.7), A-66
var straight: PackedByteArray = PackedByteArray()                  ## by projectile local index: 1 = no gravity, no transport
var turn_rad_per_s: PackedFloat32Array = PackedFloat32Array()      ## by weapon local index: guided re-aim limit
var lock_break_agl: PackedFloat32Array = PackedFloat32Array()      ## by projectile local index: a guided shot loses a target under this AGL (m), 0 = never (GD-09, 02 s4.4)
var lock_break_flip_min: PackedFloat32Array = PackedFloat32Array() ## by projectile local index: flip lock-break window near edge (m)
var lock_break_flip_max: PackedFloat32Array = PackedFloat32Array() ## by projectile local index: far edge (m); 0 = the flip never breaks a lock

var _resolved: Array[ResolvedDefs] = []
var ship_table: Array[ShipDef] = []            ## [(owner slot or NEUTRAL) * ship_count + local]: step 5's lookup
var ship_count: int = 0


func _init(cs: ContentSet) -> void:
	content = cs
	rules = cs.rules
	common = cs.flight_common
	ground_common = cs.ground_common
	economy = cs.economy
	base = DoctrineResolver.resolve(null, cs.ships, cs.ground_units, cs.structures, cs.weapons, cs.projectiles)
	ship_count = cs.ships.size()
	var _a: int = _resolved.resize(NEUTRAL + 1)
	var _b: int = ship_table.resize((NEUTRAL + 1) * ship_count)
	for p: int in NEUTRAL + 1:
		_bind(p, base)
	var np: int = cs.projectiles.size()
	var e: int = projectile_radius.resize(np) | straight.resize(np) | turn_rad_per_s.resize(cs.weapons.size())
	e |= pad_radius_by_def.resize(DefRanges.STRUCTURE_BASE + cs.structures.size()) | height_by_def.resize(DefRanges.STRUCTURE_BASE + cs.structures.size())
	e |= launch_pad_by_def.resize(DefRanges.STRUCTURE_BASE + cs.structures.size()) | open_pad_by_def.resize(DefRanges.STRUCTURE_BASE + cs.structures.size())
	e |= capture_s_by_def.resize(DefRanges.STRUCTURE_BASE + cs.structures.size()) | contest_radius_by_def.resize(DefRanges.STRUCTURE_BASE + cs.structures.size())
	e |= capturer_by_def.resize(DefRanges.SHIP_BASE + cs.ships.size())
	e |= bomb_mult_by_def.resize(DefRanges.STRUCTURE_BASE + cs.structures.size()) | fuse_delay_s.resize(np)
	e |= lock_break_agl.resize(np) | lock_break_flip_min.resize(np) | lock_break_flip_max.resize(np)
	assert(e == OK)
	for i: int in np:
		var pd: ProjectileDef = cs.projectiles[i]
		projectile_radius[i] = pd.radius_m
		straight[i] = 1 if not pd.gravity and not pd.transport else 0
		fuse_delay_s[i] = pd.fuse_delay_s
		lock_break_agl[i] = pd.lock_break_agl_m
		lock_break_flip_min[i] = pd.lock_break_flip_min_m
		lock_break_flip_max[i] = pd.lock_break_flip_max_m
	for w: int in cs.weapons.size():
		turn_rad_per_s[w] = deg_to_rad(cs.weapons[w].turn_rate_dps)
	pad_radius_by_def.fill(0.0)
	height_by_def.fill(0.0)
	launch_pad_by_def.fill(0)
	open_pad_by_def.fill(0)
	capture_s_by_def.fill(0.0)
	contest_radius_by_def.fill(0.0)
	capturer_by_def.fill(0)
	bomb_mult_by_def.fill(1.0)
	for k: int in cs.structures.size():
		var sd: StructureDef = cs.structures[k]
		pad_radius_by_def[DefRanges.STRUCTURE_BASE + k] = sd.pad_radius_m if sd.pads > 0 else 0.0
		height_by_def[DefRanges.STRUCTURE_BASE + k] = sd.height_m
		launch_pad_by_def[DefRanges.STRUCTURE_BASE + k] = 1 if sd.raw.get("launch_pad", false) == true else 0   # needs content: typed field
		capture_s_by_def[DefRanges.STRUCTURE_BASE + k] = sd.capture_s
		contest_radius_by_def[DefRanges.STRUCTURE_BASE + k] = sd.contest_radius_m
		open_pad_by_def[DefRanges.STRUCTURE_BASE + k] = 1 if capture_s_by_def[DefRanges.STRUCTURE_BASE + k] > 0.0 else 0
		bomb_mult_by_def[DefRanges.STRUCTURE_BASE + k] = Def.num(sd.raw.get("structure_bomb_mult", 1.0))   # needs content: typed field
	for k: int in cs.ships.size():
		capturer_by_def[DefRanges.SHIP_BASE + k] = 1 if cs.ships[k].captures else 0
	if economy != null:
		unsupplied_rate_mult = Def.num(economy.raw.get("unsupplied_rate_mult", 1.0))
	if rules != null:
		vision_hz = maxi(roundi(Def.num(rules.raw.get("vision_hz", float(DEFAULT_VISION_HZ)))), 1)


## Resolves `doctrine` for player `slot`; false (base defs kept) for an unknown doctrine id.
func resolve(slot: int, doctrine: StringName) -> bool:
	var d: DoctrineDef = null
	if doctrine != &"":
		for dd: DoctrineDef in content.doctrines:
			if dd.id == doctrine:
				d = dd
		if d == null:
			_bind(slot, base)
			return false
	var c: ContentSet = content
	_bind(slot, DoctrineResolver.resolve(d, c.ships, c.ground_units, c.structures, c.weapons, c.projectiles))
	return true


func resolved(owner: int) -> ResolvedDefs:
	return _resolved[owner if owner >= 0 and owner < NEUTRAL else NEUTRAL]


## The ShipDef of `def_id` as owner u8 `owner` flies it; null for a non-ship def.
func ship(owner: int, def_id: int) -> ShipDef:
	var i: int = def_id - DefRanges.SHIP_BASE
	if i < 0 or i >= ship_count:
		return null
	return ship_table[(owner if owner >= 0 and owner < NEUTRAL else NEUTRAL) * ship_count + i]


## EntityStore.K_* of an entity def_id; -1 for weapons, projectiles and unknown ids.
func entity_kind(def_id: int) -> int:
	match DefRanges.kind_of(def_id):
		DefRanges.K_SHIP:
			return EntityStore.K_SHIP if def_id - DefRanges.SHIP_BASE < ship_count else -1
		DefRanges.K_GROUND:
			return EntityStore.K_GROUND if base.ground_unit(def_id) != null else -1
		DefRanges.K_STRUCTURE:
			return EntityStore.K_STRUCTURE if base.structure(def_id) != null else -1
	return -1


## Full HP of `def_id` for owner `owner` (doctrine-resolved); 0 when unknown.
func hp_max(owner: int, def_id: int) -> float:
	var r: ResolvedDefs = resolved(owner)
	var s: ShipDef = r.ship(def_id)
	if s != null:
		return float(s.hp)
	var g: GroundUnitDef = r.ground_unit(def_id)
	if g != null:
		return float(g.hp)
	var t: StructureDef = r.structure(def_id)
	return float(t.hp) if t != null else 0.0


## Ore / ice cost of a unit or structure def (doctrine-resolved); (-1, -1) when not buildable as a unit/structure.
func cost(owner: int, def_id: int) -> Vector2i:
	var r: ResolvedDefs = resolved(owner)
	var s: ShipDef = r.ship(def_id)
	if s != null:
		return Vector2i(s.cost_ore, s.cost_ice)
	var g: GroundUnitDef = r.ground_unit(def_id)
	if g != null:
		return Vector2i(g.cost_ore, g.cost_ice)
	var t: StructureDef = r.structure(def_id)
	return Vector2i(t.cost_ore, t.cost_ice) if t != null else Vector2i(-1, -1)


func possessable(def_id: int) -> bool:
	var s: ShipDef = base.ship(def_id)
	if s != null:
		return s.possessable
	var g: GroundUnitDef = base.ground_unit(def_id)
	if g != null:
		return g.possessable
	var t: StructureDef = base.structure(def_id)
	return t != null and t.possessable


## Collision radius at spawn: bounding_radius for units; for structures the footprint half-diagonal on the
## GRID_BUILD grid (interim until Build, TA-19, sizes structures) or the pad radius, whichever is larger.
func radius_of(def_id: int) -> float:
	var s: ShipDef = base.ship(def_id)
	if s != null:
		return s.bounding_radius
	var g: GroundUnitDef = base.ground_unit(def_id)
	if g != null:
		return g.bounding_radius
	var t: StructureDef = base.structure(def_id)
	if t == null:
		return 0.0
	var cell_m: float = build_cell_m()
	var w: int = t.footprint[0] if t.footprint.size() > 0 else 1
	var h: int = t.footprint[1] if t.footprint.size() > 1 else w
	return maxf(Vector2(float(w), float(h)).length() * cell_m * 0.5, pad_radius_by_def[def_id])


## Edge of one GRID_BUILD cell in metres (footprints are counted in these).
static func build_cell_m() -> float:
	return Sphere.PLANET_RADIUS * PI * 0.5 / float(Sphere.GRID_BUILD)


func _bind(slot: int, r: ResolvedDefs) -> void:
	_resolved[slot] = r
	for i: int in ship_count:
		ship_table[slot * ship_count + i] = r.ships[i]
