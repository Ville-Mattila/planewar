class_name NetUnknown
## The 04 s3.7 / s5.6 "unknown" classification of NetSimView: which SimView accessor of which replicated entity this
## client does not receive (the accessor then returns the SimView default). Per accessor, so the HUD can ask about one
## field; NetSimView.unknown(id) is "any field of id unknown". Static.

## Never received for any entity: no 04 s3.7 row (overlay, cargo, cargo_kind: R0 B.23 A-116; `link` left in NET-63: the wreck's
## tow end is received, see `field`), a TEAM_DETAIL row NET-39
## has not landed, the LANDING event not routed (landing_grade_last). `shield01` (a dome def's tier-A charge byte, flags bit 6
## the gate) and `wreck_ore` (the wreck's hp byte x the from-def hp) left NEVER in NET-66; shield01 is unknown for a dome that is up while no byte is held.
## barrel_elevation left NEVER in NET-61: unknown for a def with a barrel while no tier-A value is held (R0 B.31 A-152).
## While this list is non-empty every entity is `unknown` as a whole.
const NEVER: PackedStringArray = [
	"overlay", "cargo", "cargo_kind",
	"pad_queue", "pad_occupant", "order_head", "order_issuer", "pending_order", "supply01", "production_queue",
	"production_progress01", "auto_replenish_target", "field_remaining", "player_score",
	"landing_grade_last", "team_owed",
]
## Pilot block fields (own possessed unit only, 04 s3.7); dock_state falls back to flags bit 2 elsewhere but is unknown.
const PILOT: PackedStringArray = [
	"fuel01", "ammo", "bombs", "rockets", "boost_state", "boost_cooldown01", "flip_cooldown01", "dock_state", "service_progress",
	"incoming_rockets",
]


## True when `accessor` of roster index `i` (a live entry of `v`) is not received.
static func field(v: NetSimView, i: int, accessor: StringName) -> bool:
	var a: String = String(accessor)
	if NEVER.has(a):
		return true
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
			return not NetTow.is_wreck_index(i) or v.tow.link_unknown(i, v.flags_byte(i))   # ship / pad ends: NET-39; the tow end: NET-63 (A-165)
		"radius":
			return v.defs.kind_of(v.roster.def_of(i), i) == NetSimView.K_WRECK   # split wrecks show the hull's def radius (R0 B.22 A-114)
	return false
