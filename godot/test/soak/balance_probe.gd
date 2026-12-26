class_name BalanceProbe
extends RefCounted
## GD-24: the 02 s18.5 probe. It only reads the world: `on_tick` takes the events the session already drained and the
## world as the step left it, `finish` returns this match's fields of one results.jsonl line: `bal` with every id
## BAL-01..34 and `bal_null` with the reason of each null one. Formats and reasons: test/soak/README.md.

const FIELDS: int = 34
const SECONDS_PER_MINUTE: float = 60.0

var possessions: int = 0       ## POSSESSED events by a bot slot (commander_only asserts 0)
var ticks: int = 0
var ctx: BalanceCtx = null
var combat: BalanceCombat = null
var flight: BalanceFlight = null
var economy: BalanceEconomy = null

var _config_id: StringName
var _seed: int = 0
var _commander_only: bool = false
var _bal: Dictionary = {}
var _null: Dictionary = {}


func _init(config_id: StringName, seed_value: int) -> void:
	_config_id = config_id
	_seed = seed_value


## The world of the match, after its setup (start kits placed, their events drained).
func bind(world: SimWorld, content: ContentSet, setup: MatchSetup, ai: AiDriver, commander_only: bool = false) -> void:
	ctx = BalanceCtx.new(world, content, setup, ai)
	_commander_only = commander_only
	combat = BalanceCombat.new(ctx)
	flight = BalanceFlight.new(ctx)
	economy = BalanceEconomy.new(ctx, flight)


## Once per step, after it: `events` are the ones drained for that step.
func on_tick(view: SimView, events: Array[SimEvent]) -> void:
	ticks += 1
	ctx.tick = view.tick()
	combat.begin_tick()
	for ev: SimEvent in events:
		_register(ev)
		combat.on_event(ev)
		flight.on_event(ev)
		economy.on_event(ev)
		if ev.kind == SimEvent.Kind.POSSESSED:
			var slot: int = ev.b
			if ctx.setup.slot_of(slot) != null and ctx.setup.slot_of(slot).kind == PlayerTable.KIND_BOT:
				possessions += 1
	flight.on_tick()
	economy.on_tick()
	combat.end_tick()


## The probe's fields of this match; `winner` is the winning team, -1 for a draw or an unended match.
func finish(winner: int) -> Dictionary:
	_bal = {}
	_null = {}
	if ctx == null:
		for i: int in FIELDS:
			_put(i + 1, null, "the match did not start")
	else:
		_checkpoints()
		_outcome(winner)
		_economy_fields()
		_combat_fields()
		_flight_fields()
	var slots: Array = []
	if ctx != null:
		for m: MatchSlot in ctx.setup.slots:
			slots.append({"slot": m.slot, "team": m.team, "doctrine": String(m.doctrine), "tier": String(m.difficulty)})
	return {"bal": _bal, "bal_null": _null, "slots": slots, "probe_config": String(_config_id), "probe_seed": _seed}


static func id_of(n: int) -> String:
	return "BAL-%02d" % n


# Writes field `n`; a null needs its reason.
func _put(n: int, value: Variant, why: String = "") -> void:
	_bal[id_of(n)] = value
	if typeof(value) == TYPE_NIL:
		_null[id_of(n)] = why


func _ran_to(seconds: float) -> bool:
	return float(ctx.tick) / float(ctx.hz) >= seconds


func _ended() -> bool:
	return economy.end_reason >= 0


func _per_slot(d: Dictionary) -> Array:
	var out: Array = []
	for m: MatchSlot in ctx.setup.slots:
		out.append(d.get(m.slot))
	return out


func _register(ev: SimEvent) -> void:
	match ev.kind:
		SimEvent.Kind.SPAWN, SimEvent.Kind.BUILD_STARTED:
			var _e: BalanceEntity = ctx.register(ev.a, ev.b, ev.team)
		SimEvent.Kind.WRECK_SPAWNED:
			var w: BalanceEntity = ctx.register(ev.a, ev.b, -1)
			w.kind = EntityStore.K_WRECK


# BAL-02..08: first-time checkpoints and match length.
func _checkpoints() -> void:
	if _ended():
		_put(1, {"mode": String(ctx.setup.mode), "length_s": ctx.seconds(ctx.tick)})
	else:
		_put(1, null, "the run stopped before the match ended")
	_put(2, _per_slot(flight.first_dart))
	_put(3, _per_slot(flight.first_outpost))
	_time(4, combat.first_contact, "no enemy damage in the match")
	_time(5, combat.first_structure_tick, "no structure was destroyed by an enemy")
	_time(6, flight.first_bomber, "no Bomber was airborne")
	var pole: int = economy.pole_first
	if pole >= 0 or _ran_to(BalanceEconomy.POLE_BY_S) or _ended():
		var by: bool = pole >= 0 and float(pole) / float(ctx.hz) <= BalanceEconomy.POLE_BY_S
		_put(7, {"first_s": ctx.seconds(pole) if pole >= 0 else null, "by_16min": by})
	else:
		_put(7, null, "the run stopped before 16:00 with no pole contested")
	if _ended() or economy.exposure:
		var hard: Variant = null
		if _ended():
			hard = economy.end_reason == MatchJudge.EndReason.HARD_END_VALUE
		_put(8, {"exposure": economy.exposure, "hard_end": hard})
	else:
		_put(8, null, "the run stopped before Core Exposure and the match end")


func _time(n: int, tick: int, why: String) -> void:
	if tick >= 0:
		_put(n, ctx.seconds(tick))
	else:
		_put(n, null, why)


# BAL-09, 10, 23, 24, 27, 34: who won.
func _outcome(winner: int) -> void:
	var teams: PackedInt32Array = ctx.setup.teams()
	var one_v_one: bool = ctx.setup.slots.size() == 2 and teams.size() == 2
	if not _ended():
		for n: int in [9, 10, 23, 24, 27, 34]:
			_put(n, null, "the run stopped before the match ended")
		return
	var by_slot: Array = []
	for m: MatchSlot in ctx.setup.slots:
		by_slot.append(m.team)
	_put(9, {"winner_team": winner, "team_of_slot": by_slot})
	if one_v_one:
		var a: MatchSlot = ctx.setup.slots[0]
		var b: MatchSlot = ctx.setup.slots[1]
		var won: MatchSlot = a if a.team == winner else (b if b.team == winner else null)
		_put(10, {"pair": [String(a.doctrine), String(b.doctrine)],
			"winner": String(won.doctrine) if won != null else null})
	else:
		_put(10, null, "a Doctrine pairing is defined for 1v1 only")
	_behind(winner)
	if combat.first_structure_team >= 0:
		_put(24, {"first_team": combat.first_structure_team, "won": combat.first_structure_team == winner})
	else:
		_put(24, null, "no structure was destroyed by an enemy")
	_ladder(winner, one_v_one)
	if not _commander_only:
		_put(34, null, "measured in the commander_only config only")
	elif possessions > 0:
		_put(34, null, "a bot possessed a unit, so the match is not commander-only")
	else:
		var normal: MatchSlot = null
		for m: MatchSlot in ctx.setup.slots:
			if m.difficulty == &"normal":
				normal = m
		_put(34, {"won": normal != null and normal.team == winner})


func _behind(winner: int) -> void:
	if economy.values_at_15.is_empty():
		_put(23, null, "the match ended before 15:00")
		return
	var teams: PackedInt32Array = ctx.setup.teams()
	var lead: int = 0
	for t: int in teams:
		lead = maxi(lead, economy.values_at_15[t])
	for t: int in teams:
		if float(lead - economy.values_at_15[t]) >= BalanceEconomy.BEHIND_FRACTION * float(lead) and lead > 0:
			_put(23, {"behind_team": t, "won": t == winner})
			return
	_put(23, null, "no team was 30 % or more behind in structure value at 15:00")


func _ladder(winner: int, one_v_one: bool) -> void:
	if not one_v_one or ctx.setup.slots[0].difficulty == ctx.setup.slots[1].difficulty:
		_put(27, null, "needs a 1v1 between two different tiers")
		return
	var tiers: Array = []
	var won: Variant = null
	for m: MatchSlot in ctx.setup.slots:
		tiers.append(String(m.difficulty))
		if m.team == winner:
			won = String(m.difficulty)
	_put(27, {"tiers": tiers, "winner": won})


func _economy_fields() -> void:
	var eco: BalanceEconomy = economy
	var total: int = 0
	for v: int in eco.gross_income():
		total += v
	_put(11, eco.ship_ore.duplicate())
	_put(12, eco.tower_ore.duplicate())
	_put(17, _shares(eco.ice_low_s))
	_put(18, {"at_cap": _shares(eco.ore_full_s), "peak_share": _peaks()})
	var unspent: Dictionary = {}
	for at: int in BalanceEconomy.UNSPENT_AT_S:
		unspent[str(floori(float(at) / SECONDS_PER_MINUTE))] = eco.unspent.get(at)
	if eco.unspent.is_empty():
		_put(19, null, "the match ended before 10:00")
	else:
		_put(19, unspent)
	_put(20, {"below_1": _shares(eco.power_below_1_s), "below_half": _shares(eco.power_below_half_s)})
	var income: Dictionary = {}
	for at: int in BalanceEconomy.INCOME_AT_S:
		income[str(floori(float(at) / SECONDS_PER_MINUTE))] = eco.income.get(at)
	if eco.income.is_empty():
		_put(21, null, "the match ended before 5:00")
	else:
		_put(21, income)
	_put(22, {"salvage_ore": roundi(eco.salvage_ore), "income_ore": total})
	_put(28, float(eco.at_unit_cap_s) / float(eco.samples) if eco.samples > 0 else 0.0)
	var share: float = eco.largest_share_of_four()
	if share >= 0.0:
		_put(33, snappedf(share, 0.001))
	else:
		_put(33, null, "needs a 4-player team that spent Ore and a match of 5:00 or more")


func _peaks() -> Array:
	var out: Array = []
	for t: int in economy.peak_share:
		var v: float = economy.peak_share[t]
		out.append(snappedf(v, 0.001))
	return out


# Share of the sampled seconds, one entry per team that was sampled.
func _shares(counts: Dictionary) -> Array:
	var out: Array = []
	for t: int in economy.seconds_sampled:
		var n: int = economy.seconds_sampled[t]
		var c: int = counts.get(t, 0)
		out.append(snappedf(float(c) / float(maxi(n, 1)), 0.001))
	return out


func _combat_fields() -> void:
	_put(13, combat.deaths.duplicate())
	var dmg: Dictionary = {}
	for k: String in combat.structure_damage:
		var v: float = combat.structure_damage[k]
		dmg[k] = roundi(v)
	_put(14, dmg)
	var shields: Dictionary = combat.shield_damage()
	if shields.is_empty():
		_put(29, null, "no bomb or rocket met a shield dome or a structure under one")
	else:
		_put(29, shields)
	_put(30, combat.wrecks_near_refinery())
	if combat.core_lost_early or _ran_to(BalanceCombat.CORE_LOSS_S) or _ended():
		_put(31, combat.core_lost_early)
	else:
		_put(31, null, "the run stopped before 10:00")


func _flight_fields() -> void:
	_put(15, flight.docks.duplicate())
	_put(16, {"sortie_s": Array(flight.sorties_s), "returns": flight.returns.duplicate()})
	_put(25, flight.band_s.duplicate())
	var ages: PackedFloat64Array = flight.harvester_ages_s()
	_put(26, {"died_s": Array(flight.harvester_lives_s), "alive_age_s": Array(ages), "alive_at_end": ages.size()})
	var transit: PackedFloat64Array = flight.transit_s()
	if transit.is_empty():
		_put(32, null, "Core-to-Core transit is defined for 1v1 only" if ctx.setup.slots.size() != 2
				else "the match did not start with two Cores")
	else:
		_put(32, Array(transit))
