class_name BalanceCombat
extends RefCounted
## GD-24: damage, deaths, wrecks and shields of one match (BAL-04, 05, 13, 14, 29, 30, 31; the first-structure team of
## BAL-24). Attribution reads the HIT / DEATH events, the step's collision contacts and the shield domes' charge.

const CORE_LOSS_S: float = 600.0        ## BAL-31
const WRECK_REFINERY_M: float = 1500.0  ## BAL-30

var first_contact: int = -1
var first_structure_tick: int = -1
var first_structure_team: int = -1       ## the team that destroyed it
var core_lost_early: bool = false
var absorbed: float = 0.0                ## damage taken by shield domes
var dome_dealt: float = 0.0              ## bomb + rocket damage on enemy structures inside a dome's radius
var deaths: Dictionary = {"ship_guns": 0, "rockets": 0, "towers": 0, "bombs": 0, "terrain_ram_overspeed": 0, "other": 0}
var structure_damage: Dictionary = {"bombs": 0.0, "rockets": 0.0, "guns": 0.0, "siege_crawler": 0.0,
	"rail_lance": 0.0, "other": 0.0}

var _ctx: BalanceCtx
var _rammed: Dictionary = {}     ## ids in a RAM contact this tick
var _crashed: Dictionary = {}    ## ids whose LANDING was graded CRASH this tick
var _bombers: Dictionary = {}    ## attacker ids with a BOMB_IMPACT this tick
var _wrecks: Dictionary = {}     ## ship wreck id near a Refinery -> true while it still exists
var _salvaged: int = 0
var _expired: int = 0
var _charge: Dictionary = {}     ## dome slot -> charge at the end of the previous tick
var _absorbed_count: int = 0
var _hp: Dictionary = {}         ## structure id -> HP left, as of the end of the previous step (BAL-14 applied damage)
var _dome: bool = false          ## a projectile met a dome or a structure under one (BAL-29 has a denominator)


func _init(ctx: BalanceCtx) -> void:
	_ctx = ctx
	end_tick()


## Before the tick's events: the RAM contacts and what the domes absorbed in this step.
func begin_tick() -> void:
	_rammed.clear()
	_crashed.clear()
	_bombers.clear()
	var c: Collision = _ctx.world.collision
	for k: int in c.contact_count:
		if c.c_kind[k] == Collision.C_RAM:
			_rammed[c.c_a[k]] = true
			_rammed[c.c_b[k]] = true
	_track_domes()


func on_event(ev: SimEvent) -> void:
	match ev.kind:
		SimEvent.Kind.HIT:
			_hit(ev)
		SimEvent.Kind.BOMB_IMPACT:
			_bombers[ev.a] = true
		SimEvent.Kind.LANDING:
			if ev.extra.size() > 0 and ev.extra[0] == LandingGrade.Grade.CRASH:
				_crashed[ev.a] = true
		SimEvent.Kind.DEATH:
			_death(ev)
		SimEvent.Kind.WRECK_SPAWNED:
			if DefRanges.kind_of(ev.b) == DefRanges.K_SHIP and _near_refinery(ev.pos):
				_wrecks[ev.a] = true
		SimEvent.Kind.WRECK_SALVAGED:
			if _wrecks.erase(ev.a):
				_salvaged += 1


## BAL-30: ship wrecks within 1,500 m of a finished Refinery whose fate is known.
func wrecks_near_refinery() -> Dictionary:
	return {"salvaged": _salvaged, "expired": _expired, "open_at_end": _wrecks.size()}


## After the step's events: the structures' HP, what the next step's hits can take at most.
func end_tick() -> void:
	var st: EntityStore = _ctx.world.store()
	_hp.clear()
	for s: int in st.structures:
		_hp[st.id_of(s)] = st.hp[s]


## BAL-29's two sides; empty when no bomb or rocket met a shield dome or a structure under one.
func shield_damage() -> Dictionary:
	return {"absorbed": roundi(absorbed), "dealt": roundi(dome_dealt)} if _dome else {}


## `guns`, `rockets`, `bombs`, `towers`, `rail_lance`, `siege_crawler` or `other`: what `source` hit a `target_kind`
## with for `value` damage. A ship with a gun and a heavier weapon is told apart by the gun's maximum roll.
func source_of(source: BalanceEntity, target_kind: int, value: float) -> StringName:
	if source.kind == EntityStore.K_STRUCTURE:
		return &"rail_lance" if source.def_name == &"rail_lance" else &"towers"
	if source.kind == EntityStore.K_GROUND:
		return &"siege_crawler" if source.def_name == &"siege_crawler" else &"other"
	var sd: ShipDef = _ctx.defs.ship(source.owner, source.def_id)
	if sd == null:
		return &"other"
	var gun: WeaponDef = _ctx.weapon(source.owner, sd.primary_weapon)
	var second: WeaponDef = _ctx.weapon(source.owner, sd.secondary_weapon)
	if gun != null:
		var mult: float = gun.structure_mult if target_kind == EntityStore.K_STRUCTURE else 1.0
		if second == null or value <= float(maxi(roundi(float(gun.damage_max) * mult), 1)):
			return &"guns"
	if second == null:
		return &"other"
	return &"bombs" if second.kind == &"bomb" else &"rockets"


func _hit(ev: SimEvent) -> void:
	var t: BalanceEntity = _ctx.entity(ev.a)
	var by: BalanceEntity = _ctx.entity(ev.b)
	if t == null or by == null or by.team == t.team:
		return
	if first_contact < 0:
		first_contact = ev.tick
	var src: StringName = source_of(by, t.kind, ev.value)
	if t.kind == EntityStore.K_SHIP:
		t.hit_tick = ev.tick
		t.hit_by = src
	elif t.kind == EntityStore.K_STRUCTURE:
		if by.kind == EntityStore.K_SHIP and _rammed.has(ev.a) and _rammed.has(ev.b):
			src = &"other"
		var key: String = String(src) if structure_damage.has(String(src)) else "other"
		var applied: float = _applied(ev.a, ev.value)
		var had: float = structure_damage[key]
		structure_damage[key] = had + applied
		if (src == &"bombs" or src == &"rockets") and _under_dome(ev.pos, t.team):
			dome_dealt += applied
			_dome = true


# HIT.value is what was asked for; a structure loses no more than it has left.
func _applied(id: int, value: float) -> float:
	if not _hp.has(id):
		return value
	var left: float = _hp[id]
	var applied: float = minf(value, left)
	_hp[id] = left - applied
	return applied


func _death(ev: SimEvent) -> void:
	var t: BalanceEntity = _ctx.entity(ev.a)
	if t == null:
		return
	var cause: int = ev.extra[0] if ev.extra.size() > 0 else -1
	if t.kind == EntityStore.K_WRECK or cause == SimEvent.DeathCause.EXPIRED:
		if _wrecks.erase(ev.a):
			_expired += 1
		return
	if cause != SimEvent.DeathCause.KILLED:
		return
	var killer: BalanceEntity = _ctx.entity(ev.b)   # a ram or a bomb kill of a ship has no HIT (DamageSink.destroy)
	if first_contact < 0 and killer != null and killer.team >= 0 and killer.team != t.team:
		first_contact = ev.tick
	if t.kind == EntityStore.K_SHIP:
		var why: String = _ship_cause(ev, t)
		var n: int = deaths[why]
		deaths[why] = n + 1
	elif t.kind == EntityStore.K_STRUCTURE:
		var by: BalanceEntity = _ctx.entity(ev.b)
		if t.def_name == &"core" and _ctx.seconds(ev.tick) < CORE_LOSS_S:
			core_lost_early = true
		if first_structure_tick < 0 and by != null and by.team != t.team:
			first_structure_tick = ev.tick
			first_structure_team = by.team


func _ship_cause(ev: SimEvent, t: BalanceEntity) -> String:
	if _rammed.has(ev.a) or _crashed.has(ev.a):
		return "terrain_ram_overspeed"
	if t.hit_tick == ev.tick:
		match t.hit_by:
			&"guns":
				return "ship_guns"
			&"rockets":
				return "rockets"
			&"towers", &"rail_lance":
				return "towers"
			&"bombs":
				return "bombs"
		return "other"
	return "bombs" if _bombers.has(ev.b) else "other"


func _near_refinery(at: Vector3) -> bool:
	var st: EntityStore = _ctx.world.store()
	for s: int in st.structures:
		if (st.flags[s] & EntityStore.F_BUILDING) == 0 and _ctx.def_name(st.def_id[s]) == &"refinery" \
				and st.pos[s].distance_to(at) <= WRECK_REFINERY_M:
			return true
	return false


# Charge lost by a dome in a step in which the sim counted an absorbed projectile. A dome that collapsed in the same
# step is skipped: its charge went to zero, absorbed or not.
func _track_domes() -> void:
	var d: ShieldDomes = _ctx.world.shields()
	var took: bool = d.absorbed_total > _absorbed_count
	_absorbed_count = d.absorbed_total
	for s: int in _ctx.world.store().structures:
		if d.dome_radius(s) <= 0.0:
			continue
		var now: float = d.charge_of(s)
		var before: float = _charge.get(s, now)
		if took and d.collapse_left(s, _ctx.tick) == 0 and before > now:
			absorbed += before - now
			_dome = true
		_charge[s] = now


func _under_dome(at: Vector3, team: int) -> bool:
	var d: ShieldDomes = _ctx.world.shields()
	var st: EntityStore = _ctx.world.store()
	for s: int in st.structures:   # a removed Core shield has neither charge nor a running collapse
		if st.team[s] == team and st.pos[s].distance_to(at) <= d.dome_radius(s) \
				and (d.charge_of(s) > 0.0 or d.collapse_left(s, _ctx.tick) > 0):
			return true
	return false
