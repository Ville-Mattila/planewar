class_name Adjutant extends RefCounted
## The Adjutant and the disconnect caretaker (05 s8, s9; AI-29): one instance serves every human slot of a session.
## `AiDriver` calls `step` each tick. A slot's profile is the player's `SET_ADJUTANT` (read from `SimView.player_state`,
## or `set_profile`); a human disconnected for `reconnect_grace_s` runs the caretaker until the tick it is back.
## It is a restricted Commander: its own `CommanderHost`, `CommandGovernor`, `EconomyManager` (rules masked per profile,
## no roster), and for the caretaker the defence response of a `MilitaryManager`. It only appends: no CANCEL, no
## auto-replenish change, no ORDER to a combat unit except the caretaker's GUARD. One slot's `player_state` is read per
## tick (round robin), plus every disconnected slot's, so nothing here scans the roster for every slot every tick.

const FORMAT: int = 1
const STAGGER: int = 4                 ## slot k thinks when (tick + 4k) % period == 0, as the bots
const WORKERS: int = 2                 ## the units it keeps: 0 Harvester, 1 Hauler (05 s8 replenishment)
const FIELDS: int = 11                 ## ints of S4 state per slot
const SEEN: int = 0                    ## the player's SET_ADJUTANT profile as last read, and its toggles
const SEEN_TOG: int = 1
const BASE: int = 2                    ## the profile in force without the caretaker, and its toggles
const BASE_TOG: int = 3
const DOWN: int = 4                    ## the disconnect tick (-1 connected)
const ACTIVE: int = 5                  ## the profile of the last step
const HIGH: int = 6                    ## HIGH + worker: the most of it seen (what "lost" is measured from)
const QUEUED_AT: int = 8               ## QUEUED_AT + worker: the last tick one was in the factory queue
const TEAM: int = 10

var prm: AdjutantParams
var economy: EconomyManager
var military: MilitaryManager
var governor: CommandGovernor
var host: CommanderHost
var st_thinks: int = 0

var _sites: MapSites
var _planner: BuildPlanner
var _bot_economy: EconomyManager       ## the Commander's: the session sets the moving sun there
var _intel: TeamIntel = null
var _run: BookRun = BookRun.new(OpeningBook.new())   ## the Adjutant has no book: an empty, never-written run
var _ctx: BookContext = BookContext.new()
var _st: PackedInt32Array = PackedInt32Array()
var _worker: PackedInt32Array = PackedInt32Array()
var _factory: PackedInt32Array = PackedInt32Array()


## `eco` is this instance's own params (its Expansion job moves a Harvester or Hauler, never a combat unit).
func _init(params: AdjutantParams, content: ContentSet, sites: MapSites, book: BookParams, eco: EconomyParams,
		mil: MilitaryParams, bot_economy: EconomyManager) -> void:
	prm = params
	_sites = sites
	_bot_economy = bot_economy
	var hz: int = content.rules.tick_hz
	_planner = BuildPlanner.new(content, book, sites)
	_planner.solar_min = eco.solar_min_factor
	for id: StringName in [&"harvester", &"hauler"]:
		var d: int = BookParams.def_of(content.entity_index, id)
		var _a: bool = _worker.push_back(d)
	for g: GroundUnitDef in content.ground_units:
		if g.def_id == _worker[0]:
			var _b: bool = _factory.push_back(BookParams.def_of(content.entity_index, g.produced_at))
	for sh: ShipDef in content.ships:
		if sh.def_id == _worker[1]:
			var _c: bool = _factory.push_back(BookParams.def_of(content.entity_index, sh.produced_at))
	eco.expand_units = PackedInt32Array([_worker[1], _worker[0]])
	economy = EconomyManager.new(eco, content, sites, _planner, book, hz)
	military = MilitaryManager.new(mil, sites, book.lock_s, hz, content.entity_index)
	governor = CommandGovernor.new(prm.governor)
	host = CommanderHost.new(content, book, _planner, hz)
	host.governor = governor
	host.announce = true
	host.idle_only = true
	_ctx.size_defs(DefRanges.END)
	var _r: int = _st.resize(PlayerTable.SLOTS * FIELDS)
	_reset()


func bind_intel(intel: TeamIntel) -> void:
	_intel = intel


## The system path of SET_ADJUTANT (`AiDriver.set_adjutant`): `profile` -1 is off.
func set_profile(slot: int, profile: int, toggles: int) -> void:
	_st[slot * FIELDS + BASE] = profile
	_st[slot * FIELDS + BASE_TOG] = toggles


## The profile slot `slot` ran in the last step (-1 none).
func profile_of(slot: int) -> int:
	return _st[slot * FIELDS + ACTIVE]


## Whether the disconnect caretaker ran `slot` in the last step.
func caretaker(slot: int) -> bool:
	return profile_of(slot) == AdjutantParams.CARETAKER


func step(tick: int, view: SimView, sink: CommandSink) -> void:
	var turn: int = tick % PlayerTable.SLOTS
	for s: int in PlayerTable.SLOTS:
		var at: int = s * FIELDS
		if s == turn or _st[at + DOWN] >= 0:
			_poll(s, view)
		var p: int = _st[at + BASE]
		var down: int = _st[at + DOWN]
		if down >= 0 and tick >= down + prm.grace_ticks:
			p = AdjutantParams.CARETAKER
		var began: bool = p == AdjutantParams.CARETAKER and _st[at + ACTIVE] != p
		_st[at + ACTIVE] = p
		if p >= 0 and (began or (tick + STAGGER * s) % prm.period_ticks[p] == 0):
			_think(s, p, tick, view, sink)


# Reads slot `s`: only a human still in the match has an Adjutant; a changed SET_ADJUTANT replaces the profile in force.
func _poll(s: int, view: SimView) -> void:
	var ps: PlayerStateView = view.player_state(s)
	var at: int = s * FIELDS
	if ps.unknown or ps.kind != PlayerTable.KIND_HUMAN or ps.eliminated:
		_clear(s)
		return
	if ps.adjutant_profile != _st[at + SEEN] or ps.adjutant_toggles != _st[at + SEEN_TOG]:
		_st[at + SEEN] = ps.adjutant_profile
		_st[at + SEEN_TOG] = ps.adjutant_toggles
		_st[at + BASE] = ps.adjutant_profile
		_st[at + BASE_TOG] = ps.adjutant_toggles
	_st[at + DOWN] = -1 if ps.connected else ps.disconnect_tick
	_st[at + TEAM] = ps.team


func _think(slot: int, p: int, tick: int, view: SimView, sink: CommandSink) -> void:
	var team: int = _st[slot * FIELDS + TEAM]
	if _intel == null or team < 0:
		return
	var perc: Perception = _intel.perception(team)
	if perc == null:
		_intel.track(team, true)   # a team without a bot: its intel starts with its first Adjutant
		return
	st_thinks += 1
	var tmap: ThreatMap = _intel.threat_map(team)
	_planner.load_view(perc, view)
	_planner.enemy_hint = CommanderBrain.enemy_hint(_planner, _sites, perc, view, slot, team)
	economy.set_sun(_bot_economy.sun_period_s, _bot_economy.sun_phase_deg)
	_planner.sun_dir = economy.sun_at(tick)
	_ctx.have_done.fill(0)
	for i: int in perc.n_own:
		if (view.flags(perc.own_id[i]) & EntityStore.F_BUILDING) == 0:
			_ctx.have_done[perc.own_def[i]] += 1
	host.tier = p
	host.ore_floor = float(prm.ore_reserve[p])
	host.ice_floor = float(prm.ice_reserve[p])
	host.bind_think(view, sink, perc, slot, tick, governor.grant(slot, p, tick), _ctx.have_done)
	var toggles: int = _st[slot * FIELDS + BASE_TOG]
	var jobs: int = prm.jobs_of(p, toggles)
	if (jobs & AdjutantParams.DO_MILITARY) != 0 and tmap != null:   # defence first (05 s7.8 priority)
		_defend(slot, team, tick, view, perc, tmap, sink)
	economy.set_rules(slot, prm.rules_of(p, toggles))
	economy.think(slot, team, tick, view, perc, tmap, host, _run, _ctx)
	_keep_workers(slot, tick, jobs, view)


# The caretaker's GUARD on its threatened structure, announced with that structure's def.
func _defend(slot: int, team: int, tick: int, view: SimView, perc: Perception, tmap: ThreatMap, sink: CommandSink) -> void:
	var since: int = _st[slot * FIELDS + DOWN] + prm.grace_ticks
	var id: int = military.defend_only(slot, tick, view, perc, tmap, host, since)
	var i: int = perc.own_id.find(id) if id != 0 else -1
	if i >= 0:
		sink.adjutant_alert(team, slot, perc.own_def[i], view.pos(id))


# 05 s8 Harvester count and replenishment: at most one PRODUCE, only while none of the unit is queued and a moment after
# the last one left the queue (the perception list is a second old). A unit with the player's own auto-replenish target
# is left to the sim: that target is never changed.
func _keep_workers(slot: int, tick: int, jobs: int, view: SimView) -> void:
	var at: int = slot * FIELDS
	var cnt: EconomyCount = economy.counts()
	for w: int in WORKERS:
		var def: int = _worker[w]
		if (jobs & AdjutantParams.DO_REQUEUE) != 0:
			_st[at + HIGH + w] = maxi(_st[at + HIGH + w], cnt.have[def])
		var fac: int = cnt.first[_factory[w]]
		if fac == 0 or view.auto_replenish_target(slot, def) > 0:
			continue
		if view.production_queue(fac).has(def):
			_st[at + QUEUED_AT + w] = tick
			continue
		var want: int = _st[at + HIGH + w] if (jobs & AdjutantParams.DO_REQUEUE) != 0 else 0
		if w == 0 and (jobs & AdjutantParams.DO_HARVEST) != 0:
			want = maxi(want, mini(economy.prm.harvesters_per_field * cnt.served_fields + economy.prm.harvesters_extra,
					economy.prm.harvesters_max))
		if cnt.have[def] < want and tick - _st[at + QUEUED_AT + w] >= 2 * prm.period_ticks[0] \
				and host.produce(def, 1) == OpeningBook.Out.DONE:
			_st[at + QUEUED_AT + w] = tick


func _clear(s: int) -> void:
	var at: int = s * FIELDS
	for f: int in FIELDS:
		_st[at + f] = 0
	for f: int in [SEEN, BASE, DOWN, ACTIVE, TEAM]:
		_st[at + f] = -1


func _reset() -> void:
	for s: int in PlayerTable.SLOTS:
		_clear(s)


## S4 bytes; empty while no slot has an Adjutant, a disconnect or anything remembered of one.
func serialize() -> PackedByteArray:
	var used: bool = false
	for s: int in PlayerTable.SLOTS:
		var at: int = s * FIELDS
		used = used or _st[at + BASE] >= 0 or _st[at + DOWN] >= 0 or _st[at + ACTIVE] >= 0 or _st[at + SEEN] >= 0
	if not used:
		return PackedByteArray()
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.put_u8(FORMAT)
	for v: int in _st:
		b.put_32(v)
	for part: PackedByteArray in [economy.serialize(), military.serialize(), governor.serialize()]:
		b.put_u32(part.size())
		var _e: Error = b.put_data(part)
	return b.data_array


## Empty bytes reset; false (reset) on malformed bytes or another FORMAT.
func deserialize(bytes: PackedByteArray) -> bool:
	_reset()
	var _a: bool = economy.deserialize(PackedByteArray())
	var _b: bool = military.deserialize(PackedByteArray())
	var _c: bool = governor.deserialize(PackedByteArray())
	if bytes.is_empty():
		return true
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.data_array = bytes
	if bytes.size() < 1 + _st.size() * 4 or b.get_u8() != FORMAT:
		return false
	for i: int in _st.size():
		_st[i] = b.get_32()
	var parts: Array[PackedByteArray] = []
	for _i: int in 3:
		if b.get_available_bytes() < 4:
			return _drop()
		var n: int = b.get_u32()
		if b.get_available_bytes() < n:
			return _drop()
		var part: PackedByteArray = b.get_data(n)[1] if n > 0 else PackedByteArray()
		parts.append(part)
	if economy.deserialize(parts[0]) and military.deserialize(parts[1]) and governor.deserialize(parts[2]):
		return true
	return _drop()


func _drop() -> bool:
	_reset()
	return false
