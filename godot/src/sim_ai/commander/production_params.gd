class_name ProductionParams extends RefCounted
## The production manager's tables (05 s7.7, AI-26): the rosters of the `bot_profiles` tier rows (`BotProfileDef.rosters`,
## R0 A-5 / A-183) as flat arrays per (tier, MatchArc) row, the rows' Ore / Ice reserves and per-def tables built once from
## the content (base costs, the factory structure def of each unit). Session configuration; `from_content` is null when a
## tier row is missing or a roster names a class that is not a ship or ground unit. No allocation after construction.

const TIERS: PackedStringArray = ["easy", "normal", "hard", "brutal"]   ## tier index = AiDriver tier = row order
const MAX_ROW: int = 31                                                  ## roster entries per row (`ProductionManager` tries them by bitmask)
const ARCS: int = 4                                                      ## MatchArc: OPEN, EXPAND, SIEGE, OVERTIME

var harvester: int = -1                     ## the class the economy rule keeps (`set_replenish`); the manager skips it
var ore_reserve: PackedFloat32Array = PackedFloat32Array()   ## by tier
var ice_reserve: PackedFloat32Array = PackedFloat32Array()
var row_start: PackedInt32Array = PackedInt32Array()          ## by tier * ARCS + arc: first entry of the roster in `def` / `want`
var row_size: PackedInt32Array = PackedInt32Array()
var def: PackedInt32Array = PackedInt32Array()                ## the roster entries, class def ids (harvester entries dropped)
var want: PackedInt32Array = PackedInt32Array()               ## ... and their target counts
var cost_ore: PackedFloat32Array = PackedFloat32Array()       ## by def id (base costs; the sim prices the doctrine's)
var cost_ice: PackedFloat32Array = PackedFloat32Array()
var factory: PackedInt32Array = PackedInt32Array()            ## by unit def id: the structure def it is produced at (-1 none)


static func from_content(c: ContentSet) -> ProductionParams:
	var p: ProductionParams = ProductionParams.new()
	var n: int = DefRanges.END
	var _r: Array[int] = [p.cost_ore.resize(n), p.cost_ice.resize(n), p.factory.resize(n), p.row_start.resize(TIERS.size() * ARCS),
			p.row_size.resize(TIERS.size() * ARCS), p.ore_reserve.resize(TIERS.size()), p.ice_reserve.resize(TIERS.size())]
	p.cost_ore.fill(0.0)
	p.cost_ice.fill(0.0)
	p.factory.fill(-1)
	p.harvester = BookParams.def_of(c.entity_index, &"harvester")
	for sh: ShipDef in c.ships:
		p._unit(sh.def_id, sh.cost_ore, sh.cost_ice, sh.produced_at, c)
	for g: GroundUnitDef in c.ground_units:
		p._unit(g.def_id, g.cost_ore, g.cost_ice, g.produced_at, c)
	for t: int in TIERS.size():
		var row: BotProfileDef = _row(c, TIERS[t])
		if row == null or not p._read_row(t, row, c):
			return null
	return p


func _unit(d: int, ore: int, ice: int, made_at: StringName, c: ContentSet) -> void:
	cost_ore[d] = float(ore)
	cost_ice[d] = float(ice)
	factory[d] = BookParams.def_of(c.entity_index, made_at)


static func _row(c: ContentSet, id: String) -> BotProfileDef:
	for b: BotProfileDef in c.bot_profiles:
		if String(b.id) == id:
			return b
	return null


func _read_row(t: int, row: BotProfileDef, c: ContentSet) -> bool:
	ore_reserve[t] = float(row.ore_reserve)
	ice_reserve[t] = float(row.ice_reserve)
	for a: int in ARCS:
		var r: int = t * ARCS + a
		row_start[r] = def.size()
		var ros: Dictionary = row.roster_of(a)
		for k: Variant in ros.keys():
			var d: int = BookParams.def_of(c.entity_index, StringName(str(k)))
			var k_kind: int = DefRanges.kind_of(d) if d >= 0 else -1
			if k_kind != DefRanges.K_SHIP and k_kind != DefRanges.K_GROUND:
				return false
			var n: int = roundi(Def.num(ros[k]))
			if n < 0:
				return false
			if d != harvester and n > 0:
				var _a: bool = def.push_back(d)
				var _b: bool = want.push_back(n)
		row_size[r] = def.size() - row_start[r]
		if row_size[r] > MAX_ROW:
			return false
	return true


## The roster row of `tier` (0..3, clamped) in MatchArc `arc` (0..3, clamped).
static func row_of(tier: int, arc: int) -> int:
	return clampi(tier, 0, TIERS.size() - 1) * ARCS + clampi(arc, 0, ARCS - 1)
