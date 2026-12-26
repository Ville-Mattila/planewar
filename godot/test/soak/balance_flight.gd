class_name BalanceFlight
extends RefCounted
## GD-24: ships and lifetimes of one match (BAL-02, 06, 15, 16, 25, 26, 32).

const AIRBORNE_AGL_M: float = 20.0   ## 02 checkpoint definition "> 20 m AGL after production"
const DECK_AGL_M: float = 150.0      ## 02 altitude bands: Deck below, Low to LOW_AGL_M, High above; Fade by datum height
const LOW_AGL_M: float = 400.0
const SAMPLE_TICKS: int = 30
const RETURN_TICKS: int = 3
const COMBAT: Array[StringName] = [&"dart", &"lancer", &"bomber"]

var first_dart: Dictionary = {}      ## slot -> seconds
var first_outpost: Dictionary = {}   ## slot -> seconds (filled by BalanceEconomy's BUILD_DONE)
var first_bomber: int = -1
var sorties_s: PackedFloat64Array = PackedFloat64Array()
var returns: Dictionary = {"fuel": 0, "ammo": 0, "hp": 0, "other": 0}
var docks: Dictionary = {"docked": 0, "crashed": 0, "no_pad": 0}
var band_s: Dictionary = {"deck": 0, "low": 0, "high": 0, "fade": 0}
var harvester_lives_s: PackedFloat64Array = PackedFloat64Array()

var _ctx: BalanceCtx
var _transit: PackedFloat64Array = PackedFloat64Array()
var _rtb: Dictionary = {}            ## ship def name -> autopilots.json `rtb` block


func _init(ctx: BalanceCtx) -> void:
	_ctx = ctx
	for ap: AutopilotDef in ctx.content.autopilots:
		var block: Variant = ap.raw.get("rtb")
		if block is Dictionary:
			_rtb[StringName(String(ap.id).trim_prefix("ap_"))] = block
	_measure_transit()   # at the start: a match that ends by a Core kill has one Core left


func on_event(ev: SimEvent) -> void:
	match ev.kind:
		SimEvent.Kind.LAUNCHED:
			var l: BalanceEntity = _ctx.entity(ev.a)
			if l != null:
				l.sortie_start = ev.tick
		SimEvent.Kind.DOCKED:
			var d: BalanceEntity = _ctx.entity(ev.a)
			if d != null and d.sortie_start >= 0 and COMBAT.has(d.def_name):
				var _a: bool = sorties_s.push_back(_ctx.seconds(ev.tick - d.sortie_start))
			if d != null:
				d.sortie_start = -1
		SimEvent.Kind.LANDING:
			# extra = grade, q, flags (bit0 manual), v_vert, v_horiz: only autopilot landings count here.
			if ev.extra.size() > 2 and (ev.extra[2] & 1) == 0:
				_count(docks, "crashed" if ev.extra[0] == LandingGrade.Grade.CRASH else "docked")
		SimEvent.Kind.ORDER_FAILED:
			if ev.extra.size() > 0 and ev.extra[0] == ControlMachine.OrderFail.NO_PAD:
				_count(docks, "no_pad")
		SimEvent.Kind.DEATH:
			var x: BalanceEntity = _ctx.entity(ev.a)
			if x != null and x.def_name == &"harvester" and x.kind == EntityStore.K_GROUND:   # not its wreck
				var _b: bool = harvester_lives_s.push_back(_ctx.seconds(ev.tick - x.born_tick))


## Every tick: airborne and band samples once a second, return orders every RETURN_TICKS.
func on_tick() -> void:
	if _ctx.tick % SAMPLE_TICKS == 0:
		_sample()
	if _ctx.tick % RETURN_TICKS == 0:
		_watch_returns()


## The ages, seconds, of the Harvesters still alive (BAL-26's censored lifetimes).
func harvester_ages_s() -> PackedFloat64Array:
	var st: EntityStore = _ctx.world.store()
	var out: PackedFloat64Array = PackedFloat64Array()
	for s: int in st.ground:
		if _ctx.def_name(st.def_id[s]) == &"harvester":
			var _a: bool = out.push_back(_ctx.seconds(_ctx.tick - st.spawn_tick[s]))
	return out


## BAL-32: each side's Core-to-Core great circle at its own Dart's cruise speed, seconds; empty unless 1v1.
func transit_s() -> PackedFloat64Array:
	return _transit


func _measure_transit() -> void:
	var st: EntityStore = _ctx.world.store()
	var cores: Dictionary = {}
	for s: int in st.structures:
		if _ctx.def_name(st.def_id[s]) == &"core":
			cores[int(st.owner[s])] = st.pos[s]
	if _ctx.setup.slots.size() != 2 or cores.size() != 2:
		return
	var dart: int = _ctx.content.entity_index.get(&"dart", -1)
	for m: MatchSlot in _ctx.setup.slots:
		var a: Vector3 = cores[_ctx.setup.slots[0].slot]
		var b: Vector3 = cores[_ctx.setup.slots[1].slot]
		var sd: ShipDef = _ctx.defs.ship(m.slot, dart)
		if sd != null and sd.v_cruise > 0.0:
			var _a: bool = _transit.push_back(snappedf(a.angle_to(b) * Sphere.PLANET_RADIUS / sd.v_cruise, 0.1))


func _sample() -> void:
	var st: EntityStore = _ctx.world.store()
	var view: SimView = _ctx.world.view()
	var soft: float = _ctx.content.rules.ceiling_soft_m
	for s: int in st.ships:
		if (st.flags[s] & (EntityStore.F_DOCKED | EntityStore.F_LANDED)) != 0:
			continue
		var name_key: StringName = _ctx.def_name(st.def_id[s])
		var p: Vector3 = st.pos[s]
		var height: float = p.length() - Sphere.PLANET_RADIUS
		var agl: float = height - view.terrain_height(p.normalized())
		if agl > AIRBORNE_AGL_M:
			var slot: int = st.owner[s]
			if name_key == &"dart" and not first_dart.has(slot):
				first_dart[slot] = _ctx.seconds(_ctx.tick)
			elif name_key == &"bomber" and first_bomber < 0:
				first_bomber = _ctx.tick
		if COMBAT.has(name_key):
			var band: String = "fade" if height >= soft else ("deck" if agl < DECK_AGL_M else (
				"low" if agl < LOW_AGL_M else "high"))
			_count(band_s, band)


# A combat ship whose head became a system RETURN (issuer -1: the autopilot's own RTB rule, not a squad's order).
func _watch_returns() -> void:
	var st: EntityStore = _ctx.world.store()
	var view: SimView = _ctx.world.view()
	for s: int in st.ships:
		var e: BalanceEntity = _ctx.entity(st.id_of(s))
		if e == null or not COMBAT.has(e.def_name):
			continue
		var head: OrderSpec = view.order_head(e.id)
		var back: bool = head != null and head.kind == OrderSpec.Kind.RETURN and head.issuer == -1
		if back and not e.returning:
			_count(returns, _trigger(e, s))
		e.returning = back


# The 05 s6 RTB rule's terms in its order (fuel, hull, gun empty with no bombs) at the tick the RETURN is first seen;
# a Bomber with no bombs left is the s6.2 "run done" return and counts as ammunition too (a Dart keeps its gun).
func _trigger(e: BalanceEntity, s: int) -> String:
	var rule: Dictionary = _rtb.get(e.def_name, {})
	if rule.is_empty():
		return "other"
	var view: SimView = _ctx.world.view()
	var fuel_floor: float = rule.get("fuel01", 0.0)
	if _ctx.ai != null:
		fuel_floor = maxf(fuel_floor, _ctx.ai.state.rtb_floor[s])
	var hp_floor: float = rule.get("hp01", 0.0)
	if view.fuel01(e.id) < fuel_floor:
		return "fuel"
	if view.hp01(e.id) < hp_floor:
		return "hp"
	var sd: ShipDef = _ctx.defs.ship(e.owner, e.def_id)
	var rounds: float = rule.get("ammo", 0.0)
	var gun_empty: bool = sd == null or sd.primary_weapon == &"" or view.ammo(e.id) <= roundi(rounds)
	return "ammo" if view.bombs(e.id) == 0 and (gun_empty or e.def_name == &"bomber") else "other"


static func _count(d: Dictionary, key: String) -> void:
	var n: int = d[key]
	d[key] = n + 1
