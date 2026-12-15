class_name EconomyManager extends RefCounted
## The Commander's reactive economy (05 s7.5, AI-25): one instance serves every bot slot of a session. After the opening
## book hands over (`BookRun.done`), each think of a slot runs, on the book's command cap, in the 05 s7.5 spending
## order: Defence (`TowerPlacer`) > the economy deficits Power, Ice, Storage > the production roster (`ProductionManager`,
## AI-26; it leaves the Ore of an open Expansion trigger or running job, `_exp_hold`) > Expansion (`ExpansionJob`, with the
## pole Outpost) > Pads; 05's "tech" tier has no v1 rule; the Harvester roster (`set_replenish`) costs no funds and is kept
## apart. A rule that needs funds it lacks holds them
## (the rules behind it wait: FUNDS); one structure BUILD per think; reactive builds other than Defence wait while
## `max_sites` own sites assemble. It reads the team's Perception and ThreatMap, the planner's loaded lists, SimView
## reads of own entities and team totals, and public map data (MapSites, the sun). `set_rules` masks rules per slot (the
## Adjutant profiles, AI-29). S4: the per-slot clocks, the planner candidate, the job and the tower memory (`serialize`).

const FORMAT: int = 2                 ## AI-26: + the ProductionManager's bytes (1 refused)
const NONE: int = 0                 ## a rule's answer: nothing to do (or blocked): the next rule runs
const FUNDS: int = 1                ## a need waits for its cost: the rules behind it wait too
const DONE: int = 2                 ## a command went out: no further build this think

const RULE_HARVESTERS: int = 1
const RULE_ICE: int = 2
const RULE_POWER: int = 4
const RULE_STORAGE: int = 8
const RULE_EXPANSION: int = 16
const RULE_PADS: int = 32
const RULE_DEFENCE: int = 64
const RULE_ROSTER: int = 128        ## AI-26: the production roster (05 s7.7)
const RULES_ALL: int = 255

const COOL_REPLENISH: int = 0
const COOL_POWER: int = 1
const COOL_ICE: int = 2
const COOL_STORAGE: int = 3
const COOL_PADS: int = 4
const N_COOL: int = 5

const _BIT_ICE: int = 1             ## st_builds rule bit indexes (log2 of RULE_*)
const _BIT_POWER: int = 2
const _BIT_STORAGE: int = 3
const _BIT_PADS: int = 5
const _BIT_DEFENCE: int = 6

var prm: EconomyParams
var towers: TowerPlacer
var expansion: ExpansionJob
var production: ProductionManager = null   ## AI-26: the roster rule's manager (`set_production`); null: no roster rule
var sun_period_s: float = 0.0       ## the match's sun (MatchRules); 0 = fixed sun at +Z (skirmish)
var sun_phase_deg: float = 0.0
var st_builds: PackedInt32Array = PackedInt32Array()    ## [slot * 8 + rule bit index] BUILDs accepted (not S4)
var st_replenish: PackedInt32Array = PackedInt32Array()  ## Harvester rosters accepted, by slot (not S4)
var st_thinks: int = 0

var _c: ContentSet
var _sites: MapSites
var _planner: BuildPlanner
var _hz: int = 30
var _band_deg: float = 0.0
var _tok_core: SiteToken = SiteToken.parse("core")
var _rules: PackedInt32Array = PackedInt32Array()
var _cool: PackedInt32Array = PackedInt32Array()
var _full_since: PackedInt32Array = PackedInt32Array()
var _k: PackedInt32Array = PackedInt32Array()
var _k_def: PackedInt32Array = PackedInt32Array()
var _rejects: PackedInt32Array = PackedInt32Array()
var _cnt: EconomyCount
var _pb: Vector2 = Vector2.ZERO     ## this think's SimView.power_balance(team) (one read: it walks the structures)
var _sp: Vector3 = Vector3.ZERO     ## this think's SimView.stockpile(team)
var _want: int = 0                  ## this think's open Expansion trigger (`_exp_hold`)
var _free: Vector2 = Vector2.ZERO   ## this think's free Ore / Ice (stockpile - team_owed)
var _cost_ore: PackedInt32Array = PackedInt32Array()
var _cost_ice: PackedInt32Array = PackedInt32Array()


func _init(params: EconomyParams, content: ContentSet, sites: MapSites, planner: BuildPlanner, book: BookParams, tick_hz: int) -> void:
	prm = params
	_c = content
	_sites = sites
	_planner = planner
	_hz = tick_hz
	_band_deg = content.economy.solar_band_deg if content.economy != null else 0.0
	_cnt = EconomyCount.new(content)
	_cnt.set_served_m(params.field_served_m)
	_cnt.set_hold_m(params.pole_hold_m)
	towers = TowerPlacer.new(params, content, planner)
	expansion = ExpansionJob.new(params, book, _cnt.outpost, tick_hz)
	var n: int = PlayerTable.SLOTS
	var _r: Array[int] = [_rules.resize(n), _cool.resize(n * N_COOL), _full_since.resize(n), _k.resize(n), _k_def.resize(n),
			_rejects.resize(n), st_builds.resize(n * 8), st_replenish.resize(n)]
	_rules.fill(RULES_ALL)
	var _c2: Array[int] = [_cost_ore.resize(DefRanges.END), _cost_ice.resize(DefRanges.END)]
	_cost_ore.fill(0)
	_cost_ice.fill(0)
	for sd: StructureDef in content.structures:
		_cost_ore[sd.def_id] = sd.cost_ore
		_cost_ice[sd.def_id] = sd.cost_ice
	st_builds.fill(0)
	st_replenish.fill(0)
	_reset()


## AI-26: the production manager the roster rule runs (session configuration).
func set_production(p: ProductionManager) -> void:
	production = p


## The rules slot `slot` runs (RULE_* bits; RULES_ALL by default). Session configuration (an Adjutant profile).
func set_rules(slot: int, mask: int) -> void:
	_rules[slot] = mask


func set_sun(period_s: float, phase_deg: float) -> void:
	sun_period_s = period_s
	sun_phase_deg = phase_deg


## The sun's unit direction at `tick` (SunPath, the sim's own rule; the sky is public).
func sun_at(tick: int) -> Vector3:
	return SunPath.dir_at(sun_period_s, float(tick) / float(_hz), sun_phase_deg)


## The slot's own counts of the last think (tests and the bot inspector).
func counts() -> EconomyCount:
	return _cnt


## One think of handed-over bot `slot`; `ctx` = the think's BookContext (the deferred pair's gate reads it).
func think(slot: int, team: int, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, host: CommanderHost,
		run: BookRun, ctx: BookContext, tier: int = 1) -> void:
	st_thinks += 1
	_cnt.load(slot, v, perc, _planner, _sites, sun_at(tick), _band_deg)
	expansion.capture(slot, run)
	towers.observe(slot, tick, v, perc, _cnt.core)
	var m: int = _rules[slot]
	_pb = v.power_balance(team)
	_sp = v.stockpile(team)
	var owed: Vector2 = v.team_owed(team)
	_free = Vector2(_sp.x - owed.x, _sp.y - owed.y)
	var due: bool = towers.due(slot, tick, _cnt.hot_ratio(perc, tmap) if (m & RULE_DEFENCE) != 0 else 0.0, _cnt.structs_done)
	if (m & RULE_HARVESTERS) != 0:
		_harvesters(slot, tick, v, host)
	var r: int = _defence(slot, tick, perc, tmap, host) if due and (m & RULE_DEFENCE) != 0 else NONE
	if r == NONE and (m & RULE_POWER) != 0:
		r = _power(slot, tick, host)
	if r == NONE and (m & RULE_ICE) != 0:
		r = _ice(slot, tick, run, host)
	if r == NONE and (m & RULE_STORAGE) != 0:
		r = _storage(slot, team, tick, v, host)
	var hold: float = _exp_hold(slot, tick, v, run, ctx, m)
	if r == NONE and (m & RULE_ROSTER) != 0 and production != null:
		_free.x -= production.think(slot, tier, tick, v, _cnt, _free.x - hold, _free.y, host)   # one PRODUCE; its Ore leaves the funds
	if r == NONE and (m & RULE_EXPANSION) != 0:
		r = _expansion(slot, tick, run, host)
	if r == NONE and (m & RULE_PADS) != 0:
		r = _pads(slot, tick, host)


# 05 s7.5 Harvesters: 2 per Ore Field a finished own Refinery serves, + 1, at most `harvesters_max`; set_replenish.
func _harvesters(slot: int, tick: int, v: SimView, host: CommanderHost) -> void:
	if tick < _cool[slot * N_COOL + COOL_REPLENISH]:
		return
	var target: int = mini(prm.harvesters_per_field * _cnt.served_fields + prm.harvesters_extra, prm.harvesters_max)
	if v.auto_replenish_target(slot, _cnt.harvester) == target or host.cmds_left <= 0:
		return
	if host.replenish(_cnt.harvester, target) == OpeningBook.Out.DONE:
		st_replenish[slot] += 1
	else:
		_cool[slot * N_COOL + COOL_REPLENISH] = tick + prm.reject_cool_ticks


# 05 s7.5 Defence: the TowerPlacer's tower at the best fan candidate around the protected asset.
func _defence(slot: int, tick: int, perc: Perception, tmap: ThreatMap, host: CommanderHost) -> int:
	var def: int = towers.tower_type(slot, tick, _cnt.have)
	var asset: Vector3 = _cnt.protected(slot, perc, tmap)
	var dir: Vector3 = towers.site(slot, def, asset, _cnt.core, tick)
	if dir == Vector3.ZERO and def != prm.tower_low:
		def = prm.tower_low
		dir = towers.site(slot, def, asset, _cnt.core, tick)
	if dir == Vector3.ZERO:
		return NONE
	var o: int = host.build_dir(def, dir)
	if o == OpeningBook.Out.DONE:
		towers.placed(slot, tick)
		st_builds[slot * 8 + _BIT_DEFENCE] += 1
		return DONE
	return FUNDS if o == OpeningBook.Out.WAIT and not host.affordable(OpeningBook.Do.BUILD, def, 1) else NONE


# 05 s7.5 Power: projected (finished + own sites) supply / demand below `power_low` builds power, nothing above it (the
# book's power builds stop at `power_stop`, OB7). A Solar Array on the day side (the planner's sun rule) near the
# Core, else (night side) a Reactor `reactor_anchor_m` from the Core away from the enemy, never within
# `reactor_core_min_m` of a Core.
func _power(slot: int, tick: int, host: CommanderHost) -> int:
	if tick < _cool[slot * N_COOL + COOL_POWER] or _cnt.sites >= prm.max_sites:
		return NONE
	var sup: float = _pb.x + _cnt.site_supply
	var dem: float = _pb.y + _cnt.site_demand
	var ratio: float = sup / dem if dem > 0.0 else INF
	if ratio >= prm.power_low:
		return NONE
	var dir: Vector3 = _planner.resolve_site(_cnt.solar, _tok_core, slot, _k_for(slot, _cnt.solar), 0)
	if dir != Vector3.ZERO:
		return _verdict(slot, tick, _cnt.solar, host.build_dir(_cnt.solar, dir), host, COOL_POWER, _BIT_POWER)
	if _cnt.core == Vector3.ZERO:
		return _rest(slot, COOL_POWER, tick)
	var away: Vector3 = _away(_cnt.core, _planner.enemy_hint, prm.reactor_anchor_m)
	dir = _planner.resolve_at(_cnt.reactor, away, _k_for(slot, _cnt.reactor), prm.reactor_core_min_m)
	return _verdict(slot, tick, _cnt.reactor, host.build_dir(_cnt.reactor, dir), host, COOL_POWER, _BIT_POWER) if dir != Vector3.ZERO else _rest(slot, COOL_POWER, tick)


# 05 s7.5 Ice: Ice below `ice_low` or income below the sortie burn (docked ships x `ice_burn_per_docked_s`): an
# Extractor on the nearest free Cold Trap in build radius, else the home-trap Outpost pair, else a Pylon toward it.
func _ice(slot: int, tick: int, run: BookRun, host: CommanderHost) -> int:
	if tick < _cool[slot * N_COOL + COOL_ICE] or _cnt.sites >= prm.max_sites or _cnt.site_of(_cnt.extractor) > 0:
		return NONE
	var ice: float = _sp.y
	if ice >= prm.ice_low and _cnt.ice_income >= float(_cnt.docked) * prm.ice_burn_per_docked_s:
		return NONE
	var t: int = _cnt.free_trap(slot, prm.trap_reach_m)
	if t < 0:
		return _rest(slot, COOL_ICE, tick)
	var trap: Vector3 = _sites.trap_dir(t)
	var dir: Vector3 = _planner.resolve_at(_cnt.extractor, trap, _k_for(slot, _cnt.extractor), 0.0)
	if dir != Vector3.ZERO:
		return _verdict(slot, tick, _cnt.extractor, host.build_dir(_cnt.extractor, dir), host, COOL_ICE, _BIT_ICE)
	if _sites.trap_slot(t) == slot and _cnt.have[_cnt.outpost] == 0 and (expansion.used(slot) & ExpansionJob.SRC_TRAP) == 0 \
			and expansion.phase_of(slot) == ExpansionJob.Phase.IDLE and host.affordable(OpeningBook.Do.BUILD, _cnt.outpost, 1):
		expansion.start(slot, ExpansionJob.SRC_TRAP, tick)
		return expansion.step(slot, tick, run, host)
	if _cnt.site_of(_cnt.pylon) > 0 or _planner.radius_gap_m(trap) > prm.pylon_gap_m:
		return _rest(slot, COOL_ICE, tick)
	dir = _planner.resolve_at(_cnt.pylon, trap, _k_for(slot, _cnt.pylon), 0.0)
	return _verdict(slot, tick, _cnt.pylon, host.build_dir(_cnt.pylon, dir), host, COOL_ICE, _BIT_ICE) if dir != Vector3.ZERO else _rest(slot, COOL_ICE, tick)


# 05 s7.5 Storage: Ore or Ice at `storage_full_frac` of the cap for `storage_full_s`: a Refinery toward the first home
# Ore Field no own Refinery serves (none left: the roster spends it, AI-26).
func _storage(slot: int, team: int, tick: int, v: SimView, host: CommanderHost) -> int:
	var cap: Vector2i = v.stockpile_cap(team)
	var sp: Vector3 = _sp
	var full: bool = (cap.x > 0 and sp.x >= prm.storage_full_frac * float(cap.x)) or (cap.y > 0 and sp.y >= prm.storage_full_frac * float(cap.y))
	if not full:
		_full_since[slot] = -1
		return NONE
	if _full_since[slot] < 0:
		_full_since[slot] = tick
	if tick - _full_since[slot] < prm.storage_full_ticks or tick < _cool[slot * N_COOL + COOL_STORAGE]:
		return NONE
	if _cnt.sites >= prm.max_sites or _cnt.site_of(_cnt.refinery) > 0:
		return NONE
	var f: Vector3 = _cnt.unserved_home_field(slot)
	if f == Vector3.ZERO:
		return _rest(slot, COOL_STORAGE, tick)
	var dir: Vector3 = _planner.resolve_at(_cnt.refinery, f, _k_for(slot, _cnt.refinery), 0.0)
	return _verdict(slot, tick, _cnt.refinery, host.build_dir(_cnt.refinery, dir), host, COOL_STORAGE, _BIT_STORAGE) if dir != Vector3.ZERO else _rest(slot, COOL_STORAGE, tick)


# 05 s7.5 Expansion: the running job, else a trigger (the book's deferred pair gate, home fields depleted); a job starts
# only when its Outpost is affordable.
func _expansion(slot: int, tick: int, run: BookRun, host: CommanderHost) -> int:
	if expansion.phase_of(slot) != ExpansionJob.Phase.IDLE:
		return _job(slot, tick, run, host)
	if _want == 0:
		return NONE
	if not _spare(_cnt.outpost):
		return FUNDS
	expansion.start(slot, _want, tick)
	return _job(slot, tick, run, host)


# The Ore the roster leaves to Expansion: its Outpost's cost while a job runs or a trigger is open (a roster that always has
# a deficit must not starve it). Records the open trigger in `_want`.
func _exp_hold(slot: int, tick: int, v: SimView, run: BookRun, ctx: BookContext, m: int) -> float:
	_want = 0
	var idle: bool = expansion.phase_of(slot) == ExpansionJob.Phase.IDLE
	if (m & RULE_EXPANSION) != 0 and idle:
		_want = expansion.wanted(slot, run, ctx, _cnt.home_left01(slot, v) < prm.expand_field_frac, _cnt.pole_due(slot, tick, prm))
	return _cost_ore[_cnt.outpost] if (m & RULE_EXPANSION) != 0 and (_want != 0 or not idle) else 0.0


# One step of the running Outpost job; while it still moves or waits for presence its Outpost's Ore is held (FUNDS: the
# rules behind it wait), so the Pads rule does not spend what the job started on.
func _job(slot: int, tick: int, run: BookRun, host: CommanderHost) -> int:
	var r: int = expansion.step(slot, tick, run, host)
	return FUNDS if r == NONE and expansion.phase_of(slot) != ExpansionJob.Phase.IDLE else r


# 05 s7.5 Pads: one Pad per `ships_per_pad` ships (Pads and Hangars, sites included); a Hangar instead when an enemy
# Bomber was seen and a Pad stands.
func _pads(slot: int, tick: int, host: CommanderHost) -> int:
	if tick < _cool[slot * N_COOL + COOL_PADS] or _cnt.sites >= prm.max_sites:
		return NONE
	var need: int = ceili(float(_cnt.ships) / float(prm.ships_per_pad))
	if _cnt.have[_cnt.pad] + _cnt.have[_cnt.hangar] >= need:
		return NONE
	var def: int = _cnt.hangar if (towers.seen(slot) & TowerPlacer.SEEN_HANGAR) != 0 and _cnt.done[_cnt.pad] > 0 else _cnt.pad
	var dir: Vector3 = _planner.resolve_site(def, _tok_core, slot, _k_for(slot, def), 0)
	return _verdict(slot, tick, def, host.build_dir(def, dir), host, COOL_PADS, _BIT_PADS) if dir != Vector3.ZERO else _rest(slot, COOL_PADS, tick)


# A reactive BUILD's verdict: DONE resets the candidate; a placement refusal moves to the planner's next candidate and
# `max_rejects` of them rest the rule (`reject_cool_s`); a wait for the cost holds the funds.
func _verdict(slot: int, tick: int, def: int, o: int, host: CommanderHost, cool: int, rule_bit: int) -> int:
	if o == OpeningBook.Out.DONE:
		_k[slot] = 0
		_rejects[slot] = 0
		st_builds[slot * 8 + rule_bit] += 1
		return DONE
	if o == OpeningBook.Out.REJECT:
		_k[slot] = host.next_k
		_rejects[slot] += 1
		if _rejects[slot] >= prm.max_rejects:
			_cool[slot * N_COOL + cool] = tick + prm.reject_cool_ticks
			_k[slot] = 0
			_rejects[slot] = 0
		return NONE
	if o == OpeningBook.Out.FAIL:
		_cool[slot * N_COOL + cool] = tick + prm.reject_cool_ticks
		return NONE
	return FUNDS if not host.affordable(OpeningBook.Do.BUILD, def, 1) else NONE


# Production roster before expansion (05 s7.5 spending order): the team's free Ore (stockpile - owed) after
# `def`'s base cost stays >= `roster_reserve_ore`, and its Ice covers the Ice cost (the sim stays the judge of the price).
func _spare(def: int) -> bool:
	return _free.x - float(_cost_ore[def]) >= prm.roster_reserve_ore and _free.y >= float(_cost_ice[def])


# A rule that found no site rests `reject_cool_s` (05 s10: no full candidate scan on every think); NONE.
func _rest(slot: int, cool: int, tick: int) -> int:
	_cool[slot * N_COOL + cool] = tick + prm.reject_cool_ticks
	return NONE


# The candidate index for `def`: a new def starts at 0.
func _k_for(slot: int, def: int) -> int:
	if _k_def[slot] != def:
		_k_def[slot] = def
		_k[slot] = 0
		_rejects[slot] = 0
	return _k[slot]


# `metres` from `core` on the great circle away from `foe` (any tangent when there is no foe).
static func _away(core: Vector3, foe: Vector3, metres: float) -> Vector3:
	var t: Vector3 = core * core.dot(foe) - foe if foe != Vector3.ZERO else Vector3.ZERO
	if t.length_squared() == 0.0:
		t = (Vector3.UP if absf(core.y) < absf(core.x) + absf(core.z) else Vector3.RIGHT).cross(core)
	var ang: float = metres / BuildPlanner.R
	return (core * cos(ang) + t.normalized() * sin(ang)).normalized()


func serialize() -> PackedByteArray:
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.put_u8(FORMAT)
	for s: int in PlayerTable.SLOTS:
		for j: int in N_COOL:
			b.put_32(_cool[s * N_COOL + j])
		b.put_32(_full_since[s])
		b.put_32(_k[s])
		b.put_32(_k_def[s])
		b.put_32(_rejects[s])
	expansion.write(b)
	towers.write(b)
	if production != null:
		production.write(b)
	return b.data_array


## Empty bytes reset to the start state; false (state reset) on malformed bytes or another FORMAT.
func deserialize(bytes: PackedByteArray) -> bool:
	_reset()
	if bytes.is_empty():
		return true
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.data_array = bytes
	var head: int = 1 + PlayerTable.SLOTS * (N_COOL + 4) * 4
	var extra: int = ProductionManager.BYTES if production != null else 0
	if bytes.size() != head + ExpansionJob.BYTES + TowerPlacer.BYTES + extra or b.get_u8() != FORMAT:
		return false
	for s: int in PlayerTable.SLOTS:
		for j: int in N_COOL:
			_cool[s * N_COOL + j] = b.get_32()
		_full_since[s] = b.get_32()
		_k[s] = b.get_32()
		_k_def[s] = b.get_32()
		_rejects[s] = b.get_32()
	if expansion.read(b) and towers.read(b) and (production == null or production.read(b)):
		return true
	_reset()
	return false


func _reset() -> void:
	_cool.fill(0)
	_full_since.fill(-1)
	_k.fill(0)
	_k_def.fill(-1)
	_rejects.fill(0)
	expansion.reset()
	towers.reset()
	if production != null:
		production.reset()
