class_name BalanceEconomy
extends RefCounted
## GD-24: spending, income, stockpiles, power and checkpoints of one match (BAL-03, 07, 08, 11, 12, 17-23, 28, 33).
## Stockpiles are read once a sim-second through `SimView` (pure reads: `Economy.power_ratio` would refresh the sim's
## cache). Income is gross, before the storage clamp: what Harvesters unload, Cores trickle and salvage brings.

const SAMPLE_TICKS: int = 30
const CARGO_TICKS: int = 3                    ## an unloaded Harvester cannot mine again this fast
const ICE_LOW: int = 40                       ## BAL-17
const POLE_Z: float = 0.95                    ## |dir.z| above this is a pole node (the maps' poles are +-Z)
const POLE_BY_S: float = 960.0                ## BAL-07: 16:00
const VALUE_AT_S: float = 900.0               ## BAL-23: 15:00
const BEHIND_FRACTION: float = 0.3
const UNSPENT_AT_S: Array[int] = [600, 1200]  ## BAL-19
const INCOME_AT_S: Array[int] = [300, 600, 1200]  ## BAL-21, each over the preceding minute
const SPEND_AT_S: int = 300                   ## BAL-33
const TEAM_OF_FOUR: int = 4
const SHIPS: Array[StringName] = [&"dart", &"lancer", &"bomber", &"scout", &"hauler"]
const TOWERS: Array[StringName] = [&"autocannon_turret", &"flak_battery", &"missile_tower", &"rail_lance"]

var ship_ore: Dictionary = {}
var tower_ore: Dictionary = {}
var salvage_ore: float = 0.0
var pole_first: int = -1
var exposure: bool = false
var end_reason: int = -1          ## MATCH_END's MatchJudge.EndReason, -1 while the match runs
var seconds_sampled: Dictionary = {}   ## team -> sampled seconds
var ice_low_s: Dictionary = {}
var ore_full_s: Dictionary = {}
var peak_share: Dictionary = {}        ## team -> highest ore / ore cap seen
var power_below_1_s: Dictionary = {}
var power_below_half_s: Dictionary = {}
var at_unit_cap_s: int = 0
var samples: int = 0
var unspent: Dictionary = {}           ## seconds -> Array of Ore per player, one per team
var income: Dictionary = {}            ## seconds -> Array of Ore per minute per player
var values_at_15: PackedInt32Array = PackedInt32Array()
var spent_at_5: PackedInt32Array = PackedInt32Array()

var _ctx: BalanceCtx
var _flight: BalanceFlight
var _income_before: Dictionary = {}      ## seconds -> gross income per slot one minute earlier
var _gross: PackedFloat64Array = PackedFloat64Array()   ## per player slot
var _cargo: Dictionary = {}              ## Harvester id -> cargo at the last look


func _init(ctx: BalanceCtx, flight: BalanceFlight) -> void:
	_ctx = ctx
	_flight = flight
	var _e: int = _gross.resize(PlayerTable.SLOTS)
	_gross.fill(0.0)
	for k: StringName in SHIPS:
		ship_ore[String(k)] = 0
	for k: StringName in TOWERS:
		tower_ore[String(k)] = 0


func on_event(ev: SimEvent) -> void:
	match ev.kind:
		SimEvent.Kind.SPAWN:
			_pay(ev.a, ship_ore)
		SimEvent.Kind.BUILD_STARTED:
			_pay(ev.a, tower_ore)
		SimEvent.Kind.BUILD_DONE:
			_built(ev)
		SimEvent.Kind.ALERT:
			if ev.a == AlertKind.Kind.RELAY_CAPTURED:
				_pole(ev.tick)
		SimEvent.Kind.SALVAGE_DELIVERED:
			salvage_ore += ev.value
			var by: BalanceEntity = _ctx.entity(ev.a)
			if by != null and by.owner >= 0:
				_gross[by.owner] += ev.value
		SimEvent.Kind.CORE_EXPOSURE:
			exposure = true
		SimEvent.Kind.MATCH_END:
			end_reason = ev.extra[0] if ev.extra.size() > 0 else -1


func on_tick() -> void:
	if _ctx.tick % CARGO_TICKS == 0:
		_watch_cargo()
	if _ctx.tick % SAMPLE_TICKS != 0:
		return
	_trickle()
	samples += 1
	var teams: PackedInt32Array = _ctx.setup.teams()
	var view: SimView = _ctx.world.view()
	var capped: bool = false
	for t: int in teams:
		var v: TeamStateView = view.team_state(t)
		if v.eliminated:
			continue
		var ore: int = v.ore
		var cap: int = v.ore_cap
		var ice: int = v.ice
		var ratio: float = 1.0 if v.power_demand <= 0.0 else minf(v.power_supply / v.power_demand, 1.0)
		var unit_cap: int = v.unit_cap
		_add(seconds_sampled, t, 1)
		_add(ice_low_s, t, 1 if ice < ICE_LOW else 0)
		_add(ore_full_s, t, 1 if cap > 0 and ore >= cap else 0)
		var share: float = float(ore) / float(cap) if cap > 0 else 0.0
		peak_share[t] = maxf(peak_share.get(t, 0.0), share)
		_add(power_below_1_s, t, 1 if ratio < 1.0 else 0)
		_add(power_below_half_s, t, 1 if ratio < 0.5 else 0)
		for m: MatchSlot in _ctx.setup.slots:
			if m.team == t and view.player_state(m.slot).unit_count >= unit_cap:
				capped = true
	at_unit_cap_s += 1 if capped else 0
	_marks(teams)


## Gross Ore income so far, per slot of the setup.
func gross_income() -> Array[int]:
	var out: Array[int] = []
	for m: MatchSlot in _ctx.setup.slots:
		out.append(roundi(_gross[m.slot]))
	return out


# A Harvester's cargo only shrinks when it unloads, whatever the pool then takes.
func _watch_cargo() -> void:
	var st: EntityStore = _ctx.world.store()
	for s: int in st.ground:
		if _ctx.def_name(st.def_id[s]) != &"harvester":
			continue
		var id: int = st.id_of(s)
		var had: float = _cargo.get(id, 0.0)
		var has: float = st.cargo[s]
		if has < had and st.owner[s] < PlayerTable.SLOTS:
			_gross[st.owner[s]] += float(roundi(had - has))
		_cargo[id] = has


# The Core trickle of the sim-second that ends at this sample, per finished Core.
func _trickle() -> void:
	var st: EntityStore = _ctx.world.store()
	var rate: float = _ctx.content.economy.core_trickle_ore_per_s * float(SAMPLE_TICKS) / float(_ctx.hz)
	for s: int in st.structures:
		if (st.flags[s] & EntityStore.F_BUILDING) == 0 and st.owner[s] < PlayerTable.SLOTS \
				and _ctx.def_name(st.def_id[s]) == &"core":
			_gross[st.owner[s]] += rate


func _marks(teams: PackedInt32Array) -> void:
	var now: int = floori(float(_ctx.tick) / float(_ctx.hz))
	for at: int in INCOME_AT_S:
		if now == at - 60:
			_income_before[at] = gross_income()
		elif now == at and _income_before.has(at):
			var before: Array[int] = _income_before[at]
			var after: Array[int] = gross_income()
			var rate: Array[int] = []
			for i: int in after.size():
				rate.append(after[i] - before[i])
			income[at] = rate
	if UNSPENT_AT_S.has(now):
		var per_player: Array[int] = []
		for t: int in teams:
			var v: TeamStateView = _ctx.world.view().team_state(t)
			per_player.append(floori(float(v.ore) / float(maxi(v.members.size(), 1))))
		unspent[now] = per_player
	if now == int(VALUE_AT_S):
		values_at_15 = _ctx.world.judge().values_by_team()
	if now == SPEND_AT_S:
		spent_at_5 = _ctx.world.economy().build.spent_ore.duplicate()


## BAL-33: the largest single player's share of a 4-player team's Ore spent by 5:00, over every such team; -1 none.
func largest_share_of_four() -> float:
	if spent_at_5.is_empty():
		return -1.0
	var best: float = -1.0
	for t: int in _ctx.setup.teams():
		var total: int = 0
		var top: int = 0
		var n: int = 0
		for m: MatchSlot in _ctx.setup.slots:
			if m.team == t:
				n += 1
				total += spent_at_5[m.slot]
				top = maxi(top, spent_at_5[m.slot])
		if n == TEAM_OF_FOUR and total > 0:
			best = maxf(best, float(top) / float(total))
	return best


func _pay(id: int, into: Dictionary) -> void:
	var e: BalanceEntity = _ctx.entity(id)
	if e == null or not into.has(String(e.def_name)):
		return
	var sum: int = into[String(e.def_name)]
	into[String(e.def_name)] = sum + maxi(_ctx.defs.cost(e.owner, e.def_id).x, 0)


func _built(ev: SimEvent) -> void:
	var e: BalanceEntity = _ctx.entity(ev.a)
	if e == null:
		return
	if e.def_name == &"outpost" and not _flight.first_outpost.has(e.owner):
		_flight.first_outpost[e.owner] = _ctx.seconds(ev.tick)
	if e.def_name == &"ice_extractor" and absf(ev.pos.normalized().z) > POLE_Z:
		_pole(ev.tick)


func _pole(tick: int) -> void:
	if pole_first < 0:
		pole_first = tick


static func _add(d: Dictionary, key: int, n: int) -> void:
	var have: int = d.get(key, 0)
	d[key] = have + n
