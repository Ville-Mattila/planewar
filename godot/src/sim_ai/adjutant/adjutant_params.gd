class_name AdjutantParams extends RefCounted
## The Adjutant's numbers (05 s8, AI-29) from the `adjutant_*` rows of `bot_profiles.json`, indexed by the
## `SET_ADJUTANT.profile` value (assist, caretaker, economy): cadence, command rate, reserves and what the row allows;
## the caretaker's delay is `match_rules.json` `reconnect_grace_s`. Session configuration, read once.

const NONE: int = -1
const ASSIST: int = 0
const CARETAKER: int = 1
const ECONOMY: int = 2
const PROFILE_IDS: PackedStringArray = ["adjutant_assist", "adjutant_caretaker", "adjutant_economy"]

const TOGGLE_ECONOMY: int = 1       ## SET_ADJUTANT.toggles bits (05 s8)
const TOGGLE_REPLENISH: int = 2
const TOGGLE_DEFENCE: int = 4
const TOGGLE_EXPAND: int = 8
const TOGGLES_ALL: int = 15         ## the campaign assist mode (05 s8, R0 C3-10): `adjutant_assist` with `expand` on

const DO_HARVEST: int = 1           ## `jobs_of` bits: keep the Harvester count
const DO_REQUEUE: int = 2           ## re-queue lost Harvesters and Haulers
const DO_MILITARY: int = 4          ## the DEFENCE-only military manager (caretaker)

var governor: GovernorParams
var period_ticks: PackedInt32Array = PackedInt32Array()
var ore_reserve: PackedInt32Array = PackedInt32Array()
var ice_reserve: PackedInt32Array = PackedInt32Array()
var grace_ticks: int = 0

var _allow: Array[Dictionary] = []   ## the rows' `adjutant` blocks


## Null when a row is missing or has no command cap or rate.
static func from_content(c: ContentSet, book: BookParams) -> AdjutantParams:
	var p: AdjutantParams = AdjutantParams.new()
	var g: GovernorParams = GovernorParams.new()
	g.tick_hz = c.rules.tick_hz
	g.dedupe_ticks = roundi(book.dedupe_s * float(g.tick_hz))
	p.governor = g
	if c.match_rules == null:
		return null
	p.grace_ticks = roundi(c.match_rules.reconnect_grace_s * float(g.tick_hz))
	for id: String in PROFILE_IDS:
		var row: BotProfileDef = null
		for b: BotProfileDef in c.bot_profiles:
			if String(b.id) == id:
				row = b
		if row == null or row.max_commands_per_min < 1 or row.max_commands_per_think < 1 or row.think_period_ticks < 1:
			return null
		var _a: bool = g.rate_per_min.push_back(row.max_commands_per_min)
		var _b: bool = g.cap_per_think.push_back(row.max_commands_per_think)
		var _c: bool = g.lock_ticks.push_back(roundi(row.human_order_lock_s * float(g.tick_hz)))
		g.max_rate = maxi(g.max_rate, row.max_commands_per_min)
		var _d: bool = p.period_ticks.push_back(row.think_period_ticks)
		var _e: bool = p.ore_reserve.push_back(row.ore_reserve)
		var _f: bool = p.ice_reserve.push_back(row.ice_reserve)
		p._allow.append(row.adjutant)
	return p


## The reactive-economy rules (`EconomyManager.RULE_*`) profile `p` runs under `toggles`; a toggle the row forbids is
## ignored, the caretaker ignores all of them, and the economy profile builds no Ice Extractor (05 s8, R0 O-6).
func rules_of(p: int, toggles: int) -> int:
	var t: int = TOGGLES_ALL if p == CARETAKER else toggles
	var m: int = 0
	if (t & TOGGLE_ECONOMY) != 0 and _may(p, "economy"):
		m |= EconomyManager.RULE_POWER | EconomyManager.RULE_STORAGE | (0 if p == ECONOMY else EconomyManager.RULE_ICE)
	if (t & TOGGLE_DEFENCE) != 0 and _may(p, "defence") and _may(p, "towers_allowed"):
		m |= EconomyManager.RULE_DEFENCE
	if (t & TOGGLE_EXPAND) != 0 and _may(p, "expand") and _may(p, "outposts_allowed"):
		m |= EconomyManager.RULE_EXPANSION
	return m


## The `DO_*` jobs of profile `p` under `toggles`.
func jobs_of(p: int, toggles: int) -> int:
	var t: int = TOGGLES_ALL if p == CARETAKER else toggles
	var j: int = 0
	if (t & TOGGLE_ECONOMY) != 0 and _may(p, "economy"):
		j |= DO_HARVEST
	if (t & TOGGLE_REPLENISH) != 0 and _may(p, "replenish"):
		j |= DO_REQUEUE
	if _may(p, "military"):
		j |= DO_MILITARY
	return j


func _may(p: int, key: String) -> bool:
	return Def.flag(_allow[p].get(key, false))
