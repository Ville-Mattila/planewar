class_name CommanderBrain extends AiBrain
## The Commander bot's think (05 s7.2-7.3; AI-23: the opening book; the reactive managers follow in AI-25..AI-27): one
## instance serves every bot slot of a session (`AiDriver.set_brain(cls, brain, true)` + `schedule_bot`). On the slot's
## staggered tick it reads the team's `Perception` (never an entity the team does not see), fills a `BookContext`, and runs
## the slot's `BookRun` for at most the tier's command cap (05 s7.8: the `CommandGovernor`'s grant, AI-28; without one the
## `opening_book` block's `cmds_per_think` stands in, the unit tests' kits).
## The book of a slot is picked once, by weighted draw among its doctrine's books on the driver's AI RNG. S4 state: the
## slots, their book ids and runs (`serialize`).

const FORMAT_SCRIPT: int = 5           ## AI-34: FORMAT 4 plus the director section; written only when a script is bound
const FORMAT: int = 4                  ## AI-27: the military section after the runs; AI-25: the economy section after it; AI-28: the governor section last (FORMAT 1-3 refused)

var st_thinks: int = 0
var host: CommanderHost                ## the actions and their counters (`st_*`)
var military: MilitaryManager = null   ## AI-27: squads, raids, sieges (05 s7.6); null: the book only
var economy: EconomyManager = null     ## AI-25: the reactive economy after the hand-over (05 s7.5); null: none
var governor: CommandGovernor = null   ## AI-28: the command gate (05 s7.8); null: the stand-in cap per think, no rate cap
var director: ScriptedDirector = null  ## AI-34: campaign scripts (05 s7.10); null: none

var _c: ContentSet
var _p: BookParams
var _sites: MapSites
var _hz: int
var _planner: BuildPlanner
var _ctx: BookContext = BookContext.new()
var _books: Array[OpeningBook] = []
var _rng: Rng = null
var _intel: TeamIntel = null
var _slots: PackedInt32Array = PackedInt32Array()
var _teams: PackedInt32Array = PackedInt32Array()
var _runs: Array[BookRun] = []
var _no_book: OpeningBook = OpeningBook.new()   ## the doctrine run of a slot whose script replaces it (no steps)


func _init(content: ContentSet, params: BookParams, sites: MapSites, tick_hz: int) -> void:
	_c = content
	_p = params
	_sites = sites
	_hz = tick_hz
	_planner = BuildPlanner.new(content, params, sites)
	host = CommanderHost.new(content, params, _planner, tick_hz)
	_ctx.size_defs(DefRanges.END)


## AI-27: the military manager every slot's think runs after its book (and a book `raid` step feeds).
func set_military(m: MilitaryManager) -> void:
	military = m
	host.military = m


## AI-25: the reactive economy every handed-over slot runs after its book (before the military manager); it also turns on
## the planner's day-side rule for Solar Arrays (the book's too).
func set_economy(e: EconomyManager) -> void:
	economy = e
	if e != null:
		_planner.solar_min = e.prm.solar_min_factor
	host.power_low = e.prm.power_low if e != null else 0.0
	host.power_stop = e.prm.power_stop if e != null else 0.0


## AI-28: the gate every command of every slot passes (rate, dedupe, human lock); `host.governor` is the same object.
func set_governor(g: CommandGovernor) -> void:
	governor = g
	host.governor = g


## The planner the book and the reactive rules share (AI-25: the economy manager is built on it).
func planner() -> BuildPlanner:
	return _planner


## The books a doctrine's bots may open with (session configuration: from `ContentSet.build_orders` once compiled).
func set_books(books: Array[OpeningBook]) -> void:
	_books = books


## AI-34: binds campaign script `script_id` to bot `slot` before its first think; false without a director or for an
## unknown id.
func set_bot_script(slot: int, script_id: StringName) -> bool:
	return director != null and director.bind_script(slot, script_id)


func bind_rng(rng: Rng) -> void:
	_rng = rng


func bind_intel(intel: TeamIntel) -> void:
	_intel = intel


## Bot `slot`'s run (null before its first think, or when no book fits its doctrine).
func run_of(slot: int) -> BookRun:
	var i: int = _slots.find(slot)
	return _runs[i] if i >= 0 else null


func book_of(slot: int) -> OpeningBook:
	var r: BookRun = run_of(slot)
	return r.book if r != null else null


func think_bot(slot: int, tier: int, tick: int, view: SimView, sink: CommandSink) -> void:
	st_thinks += 1
	var i: int = _slots.find(slot)
	if i < 0:
		i = _register(slot, view)
	var run: BookRun = _runs[i]
	var script: ScriptSlot = director.slot_of(slot) if director != null else null
	var scripted: bool = script != null and not script.run.done
	var reactive: bool = run != null and run.book.reactive and (script == null or script.book.reactive)
	var eco: bool = economy != null and reactive
	var mil: bool = military != null and reactive
	if run == null or (run.done and not scripted and not mil and not eco) or _intel == null:
		return
	var perc: Perception = _intel.perception(_teams[i])
	if perc == null:
		return
	if not run.done or eco or scripted:
		_planner.load_view(perc, view)
		_planner.enemy_hint = enemy_hint(_planner, _sites, perc, view, slot, _teams[i])
		_planner.sun_dir = economy.sun_at(tick) if economy != null else Vector3.ZERO
	_fill(perc, view, _teams[i], tick)
	var cap: int = governor.grant(slot, tier, tick) if governor != null else _p.cmds_per_think[clampi(tier, 0, _p.cmds_per_think.size() - 1)]
	host.tier = tier
	host.bind_think(view, sink, perc, slot, tick, cap, _ctx.have_done)
	if script != null:
		director.think(slot, tick, view, perc, host, _ctx, cap)
	if not run.done and (script == null or script.run.done or script.book.mode != &"prepend"):
		var _n: int = run.book.think(run, _ctx, host, tick, _hz, _p, cap)
	var tmap: ThreatMap = _intel.threat_map(_teams[i])
	if eco and run.done:
		economy.think(slot, _teams[i], tick, view, perc, tmap, host, run, _ctx, tier)
	if mil and tmap != null:
		military.reserved = script.held if script != null else PackedInt32Array()
		military.think(slot, _teams[i], tier, tick, view, perc, tmap, host, run.done)


## `{slot, book, cursor, done, outcomes}` for the bot inspector and tests.
func debug_state(slot: int) -> Dictionary:
	var r: BookRun = run_of(slot)
	if r == null:
		return {"slot": slot, "book": &"", "cursor": 0, "done": false}
	return {"slot": slot, "book": r.book.id, "cursor": r.cursor, "done": r.done, "outcomes": r.outcome.duplicate(),
			"commands": host.st_cmds, "accepted": host.st_accepted}


func _register(slot: int, view: SimView) -> int:
	var ps: PlayerStateView = view.player_state(slot)
	var team: int = ps.team
	var script: ScriptSlot = director.slot_of(slot) if director != null else null
	var pick: OpeningBook = null
	if script == null or script.book.mode == &"prepend":
		pick = pick_book(ps.doctrine)
	var run: BookRun = BookRun.new(pick) if pick != null else null
	if run == null and script != null:
		run = BookRun.new(_no_book)
		run.done = true
	var _a: bool = _slots.push_back(slot)
	var _b: bool = _teams.push_back(team)
	_runs.append(run)
	return _slots.size() - 1


## Weighted draw among the doctrine's books on the AI RNG (the first one without an RNG); null without a book.
func pick_book(doctrine: StringName) -> OpeningBook:
	var total: float = 0.0
	for b: OpeningBook in _books:
		if b.doctrine == doctrine:
			total += b.weight
	if total <= 0.0:
		return null
	var r: float = _rng.range_f(0.0, total) if _rng != null else 0.0
	for b: OpeningBook in _books:
		if b.doctrine == doctrine:
			r -= b.weight
			if r < 0.0:
				return b
	return null


func _fill(perc: Perception, view: SimView, team: int, tick: int) -> void:
	var sp: Vector3 = view.stockpile(team)
	_ctx.t_s = float(tick) / float(_hz)
	_ctx.ore = sp.x
	_ctx.ice = sp.y
	_ctx.power01 = sp.z
	_ctx.enemy_seen = perc.n_known > 0
	_ctx.have_done.fill(0)
	_ctx.have_all.fill(0)
	for i: int in perc.n_own:
		var d: int = perc.own_def[i]
		_ctx.have_all[d] += 1
		if (view.flags(perc.own_id[i]) & EntityStore.F_BUILDING) == 0:
			_ctx.have_done[d] += 1


# 05 s7.3 `approach:nearest_enemy`: the nearest known enemy structure, else the nearest start slot of another team's
# player (the lobby is public), else the nearest other start slot of the map.
static func enemy_hint(plan: BuildPlanner, sites: MapSites, perc: Perception, view: SimView, slot: int, team: int) -> Vector3:
	var home: Vector3 = sites.slot_dir(slot)
	var best: Vector3 = Vector3.ZERO
	var best_a: float = INF
	for i: int in plan.foe_n:
		var a: float = home.angle_to(plan.foe_dir[i])
		if a < best_a:
			best_a = a
			best = plan.foe_dir[i]
	if best != Vector3.ZERO:
		return best
	for pass_other: int in 2:
		for s: int in sites.slot_count():
			if s == slot or not sites.has_slot(s):
				continue
			if pass_other == 0:
				var ps: PlayerStateView = view.player_state(s)
				if ps.team == team or ps.kind == PlayerTable.KIND_OPEN:
					continue
			var a2: float = home.angle_to(sites.slot_dir(s))
			if a2 < best_a:
				best_a = a2
				best = sites.slot_dir(s)
		if best != Vector3.ZERO:
			return best
	return perc.own_pos[0].normalized() * -1.0 if perc.n_own > 0 else Vector3.ZERO


func serialize() -> PackedByteArray:
	if _slots.is_empty() and (director == null or not director.has_scripts()):
		return PackedByteArray()
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	var with_scripts: bool = director != null and director.has_scripts()
	b.put_u8(FORMAT_SCRIPT if with_scripts else FORMAT)
	b.put_u32(_slots.size())
	for i: int in _slots.size():
		b.put_32(_slots[i])
		b.put_u8(_teams[i])
		var rb: PackedByteArray = _runs[i].serialize() if _runs[i] != null else PackedByteArray()
		b.put_u32(rb.size())
		var _e: Error = b.put_data(rb)
	var mb: PackedByteArray = military.serialize() if military != null else PackedByteArray()
	b.put_u32(mb.size())
	var _m: Error = b.put_data(mb)
	var eb: PackedByteArray = economy.serialize() if economy != null else PackedByteArray()
	b.put_u32(eb.size())
	var _x: Error = b.put_data(eb)
	var gb: PackedByteArray = governor.serialize() if governor != null else PackedByteArray()
	b.put_u32(gb.size())
	var _g: Error = b.put_data(gb)
	if with_scripts:
		var sb: PackedByteArray = director.serialize()
		b.put_u32(sb.size())
		var _s: Error = b.put_data(sb)
	return b.data_array


## Empty bytes clear the slots (and the military state); false (nothing kept) for bytes that are malformed, of another
## FORMAT or name a book this session does not have.
func deserialize(bytes: PackedByteArray) -> bool:
	_slots.clear()
	_teams.clear()
	_runs.clear()
	if bytes.is_empty():
		var ok_e: bool = economy == null or economy.deserialize(bytes)
		var ok_g: bool = governor == null or governor.deserialize(bytes)
		if director != null:
			var _d: bool = director.deserialize(bytes)
		return (military == null or military.deserialize(bytes)) and ok_e and ok_g
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.data_array = bytes
	var want: int = FORMAT_SCRIPT if director != null and director.has_scripts() else FORMAT
	if b.get_available_bytes() < 5 or b.get_u8() != want:
		return _fail()
	var n: int = b.get_u32()
	for _i: int in n:
		if b.get_available_bytes() < 9:
			return _fail()
		var slot: int = b.get_32()
		var team: int = b.get_u8()
		var len_r: int = b.get_u32()
		if b.get_available_bytes() < len_r:
			return _fail()
		var rb: PackedByteArray = b.get_data(len_r)[1]
		var run: BookRun = null
		if len_r > 0:
			run = _run_from(rb)
			if run == null:
				return _fail()
		var _a: bool = _slots.push_back(slot)
		var _t: bool = _teams.push_back(team)
		_runs.append(run)
	return _military_from(b) and _economy_from(b) and _governor_from(b) and _director_from(b)


# AI-27: the military section (u32 length + bytes); a brain without a manager accepts only an empty section.
func _military_from(b: StreamPeerBuffer) -> bool:
	if b.get_available_bytes() < 4:
		return _fail()
	var len_m: int = b.get_u32()
	if b.get_available_bytes() < len_m:
		return _fail()
	var mb: PackedByteArray = b.get_data(len_m)[1] if len_m > 0 else PackedByteArray()
	if military == null:
		return len_m == 0 or _fail()
	return military.deserialize(mb) or _fail()


# AI-25: the economy section (u32 length + bytes), the same rule.
func _economy_from(b: StreamPeerBuffer) -> bool:
	if b.get_available_bytes() < 4:
		return _fail()
	var len_e: int = b.get_u32()
	if b.get_available_bytes() < len_e:
		return _fail()
	var eb: PackedByteArray = b.get_data(len_e)[1] if len_e > 0 else PackedByteArray()
	if economy == null:
		return len_e == 0 or _fail()
	return economy.deserialize(eb) or _fail()


# AI-28: the governor section (u32 length + bytes), the same rule.
func _governor_from(b: StreamPeerBuffer) -> bool:
	if b.get_available_bytes() < 4:
		return _fail()
	var len_g: int = b.get_u32()
	if b.get_available_bytes() < len_g:
		return _fail()
	var gb: PackedByteArray = b.get_data(len_g)[1] if len_g > 0 else PackedByteArray()
	if governor == null:
		return len_g == 0 or _fail()
	return governor.deserialize(gb) or _fail()


# AI-34: the director section, last (u32 length + bytes), present only with a script bound.
func _director_from(b: StreamPeerBuffer) -> bool:
	if director == null or not director.has_scripts():
		return b.get_available_bytes() == 0 or _fail()
	if b.get_available_bytes() < 4:
		return _fail()
	var len_s: int = b.get_u32()
	if b.get_available_bytes() != len_s or len_s <= 0:
		return _fail()
	var sb: PackedByteArray = b.get_data(len_s)[1]
	return director.deserialize(sb) or _fail()


# The run in `rb`: its book is the session book whose id the bytes name.
func _run_from(rb: PackedByteArray) -> BookRun:
	if rb.size() < 8:
		return null
	var h: StreamPeerBuffer = StreamPeerBuffer.new()
	h.data_array = rb
	var _fmt: int = h.get_u8()
	var bid: String = h.get_utf8_string()
	if bid.is_empty():
		var none: BookRun = BookRun.new(_no_book)
		return none if none.deserialize(rb) else null
	for bk: OpeningBook in _books:
		if String(bk.id) == bid:
			var r: BookRun = BookRun.new(bk)
			return r if r.deserialize(rb) else null
	return null


func _fail() -> bool:
	_slots.clear()
	_teams.clear()
	_runs.clear()
	if military != null:
		var _r: bool = military.deserialize(PackedByteArray())
	if economy != null:
		var _e: bool = economy.deserialize(PackedByteArray())
	if governor != null:
		var _g: bool = governor.deserialize(PackedByteArray())
	if director != null:
		var _d: bool = director.deserialize(PackedByteArray())
	return false
