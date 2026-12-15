class_name BotProfileDef extends Def
## bot_profiles.json entry (owner 05, R0 B.1; fields typed by AI-26, R0 A-183): the tier rows `easy`, `normal`, `hard`,
## `brutal` (and, from AI-29, the `adjutant_*` rows). `promise` is `&""` for an Adjutant row (JSON null). `rosters` is
## `{phase: {class: n}}` with phase = MatchArc lowercased (`open`, `expand`, `siege`, `overtime`; R0 B.8 A-5); the
## production manager (05 s7.7) reads it through `roster_of`.

var promise: StringName = &""
var think_period_ticks: int = 0
var reaction_delay_s: float = 0.0
var max_commands_per_min: int = 0
var max_commands_per_think: int = 0
var concurrent_squads: int = 0
var vision: StringName = &"team"          ## own | team
var ghost_memory_s: float = 0.0
var rescout_s: float = 0.0
var raid_period_s: float = 0.0
var siege_period_s: float = 0.0
var human_order_lock_s: float = 0.0
var ore_reserve: int = 0
var ice_reserve: int = 0
var rosters: Dictionary = {}              ## phase (String) -> {class id (String) -> n (int)}
var books: PackedStringArray = PackedStringArray()
var adjutant: Dictionary = {}

const PHASES: PackedStringArray = ["open", "expand", "siege", "overtime"]   ## MatchArc order

const SPEC: Dictionary = {
	"n": "promise vision",
	"i": "think_period_ticks max_commands_per_min max_commands_per_think concurrent_squads ore_reserve ice_reserve",
	"f": "reaction_delay_s ghost_memory_s rescout_s raid_period_s siege_period_s human_order_lock_s",
	"d": "rosters adjutant",
	"a": "books",
}


static func from_dict(d: Dictionary) -> BotProfileDef:
	var r: BotProfileDef = BotProfileDef.new()
	r._read_common(d)
	r._fill(d, SPEC)
	return r


## The roster of MatchArc `arc` (0..3): `{class id: n}`; empty for a phase the row leaves out.
func roster_of(arc: int) -> Dictionary:
	if arc < 0 or arc >= PHASES.size():
		return {}
	var v: Variant = rosters.get(PHASES[arc], {})
	return v if v is Dictionary else {}
