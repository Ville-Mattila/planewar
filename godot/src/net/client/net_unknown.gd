class_name NetUnknown
## The 04 s3.7 / s5.6 "unknown" classification of NetSimView: which SimView accessor of which replicated entity this
## client does not receive (the accessor then returns the SimView default). Per accessor, so the HUD can ask about one
## field; NetSimView.unknown(id) is "any field of id unknown". Static.

## Not replicated by the protocol for any entity (04 s3.7 "not replicated"; R0 B.23 A-116, A-117). The tow end is
## received (NET-63); the Extractor end of `link` is not (see `field`). `wreck_life_s` has no wire source (R0 A-186.2).
const NEVER: PackedStringArray = ["overlay", "cargo", "cargo_kind", "path_grid_version", "team_owed", "wreck_life_s"]
## Rows whose decoder has not landed: the LANDING event (landing_grade_last) and the `flags` bits no wire field carries.
const PENDING: PackedStringArray = ["landing_grade_last", "flags"]
## Own-team TEAM_DETAIL rows: unknown for another team's entity and until the first TEAM_DETAIL.
const DETAIL: PackedStringArray = [
	"order_head", "order_issuer", "pending_order", "pad_queue", "pad_occupant", "production_queue",
	"production_progress01", "auto_replenish_target", "supply01",
]
## The accessors whose unknown state sets the entity's bit (A-117). The pilot block fields are not among them (no other
## entity would ever be clear); `order_head` stands for every DETAIL row.
const CARRIED: PackedStringArray = ["basis", "vel", "ai_tag", "radius", "barrel_elevation", "shield01", "link", "order_head"]
## Pilot block fields (own possessed unit only, 04 s3.7); dock_state falls back to flags bit 2 elsewhere but is unknown.
const PILOT: PackedStringArray = [
	"fuel01", "ammo", "bombs", "rockets", "boost_state", "boost_cooldown01", "flip_cooldown01", "dock_state", "service_progress",
	"incoming_rockets",
]


## True when `accessor` of roster index `i` (a live entry of `v`) is not received.
static func field(v: NetSimView, i: int, accessor: StringName) -> bool:
	var a: String = String(accessor)
	if NEVER.has(a) or PENDING.has(a):
		return true
	if DETAIL.has(a):
		return not v.detail.received or v.roster.team_of(i) != v.team_id
	if PILOT.has(a):
		return i != v.own_index()
	match a:
		"basis", "vel":
			return not v.pose.has_ori(i)                 # C tier (known blip) or no orientation record
		"ai_tag":
			return v.roster.team_of(i) != v.team_id
		"barrel_elevation":
			var d: int = v.roster.def_of(i)
			var f: BaselineFrame = v.pose.frame()
			return v.defs.valid(d) and v.defs.barrel_def[d] != 0 and (f == null or f.barrel[i] == 0)
		"shield01":
			var sd: int = v.roster.def_of(i)
			var sf: BaselineFrame = v.pose.frame()
			return v.defs.valid(sd) and v.defs.dome[sd] != 0 and (v.flags_byte(i) & Codec.FLAG_CLASS_BIT) != 0 and (sf == null or sf.barrel[i] == 0)
		"link":
			return _link_unknown(v, i)
		"radius":
			return v.defs.kind_of(v.roster.def_of(i), i) == NetSimView.K_WRECK   # split wrecks show the hull's def radius (R0 B.22 A-114)
	return false


## True when any CARRIED accessor of roster index `i` is not received (NetSimView.unknown).
static func any_carried(v: NetSimView, i: int) -> bool:
	for a: String in CARRIED:
		if field(v, i, StringName(a)):
			return true
	return false


# A wreck: the tow pair (A-165). An Extractor: its Refinery end is not replicated. A pad or a docked ship: unknown while
# neither an event nor an own-team pad row names the partner (A-116). Anything else links to nothing, known.
static func _link_unknown(v: NetSimView, i: int) -> bool:
	if NetTow.is_wreck_index(i):
		return v.tow.link_unknown(i, v.flags_byte(i))
	var d: int = v.roster.def_of(i)
	if not v.defs.valid(d):
		return true
	if v.defs.extractor[d] != 0:
		return true
	if v.defs.pad[d] != 0:
		var own: bool = v.roster.team_of(i) == v.team_id and v.detail.received
		return not own and NetTeamReads.linked_index(v, i) < 0
	return (v.flags_byte(i) & Codec.FLAG_DOCKED) != 0 and NetTeamReads.linked_index(v, i) < 0
