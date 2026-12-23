class_name BookParams extends RefCounted
## The constants of the opening-book interpreter and the build planner (05 s7.3, s7.8). Session configuration built from
## a dictionary (the `opening_book` block of `bot_profiles.json`): `from_dict` is null when a key is missing or has the wrong type. No
## literal of this lane's behaviour lives in code.

const KEYS: PackedStringArray = ["book_end_s", "max_rejects", "stall_s", "leg_timeout_s", "leg_slack_s", "leg_factor", "presence_retry_s", "lock_s", "approach_m",
		"toward_first_m", "toward_step_m", "core_ring_m", "ring_step_m", "gap_m", "slot_phase_rad", "outpost_ring_m", "outpost_cover", "move_agl_m", "presence_slack_cells", "scan_cap",
		"cmds_per_think", "dedupe_s"]

var book_end_s: float = 0.0          ## match time at which the book hands over to the reactive planner (05 s7.3: 300)
var max_rejects: int = 0             ## REJECTED_PLACEMENT results that skip a step (3)
var stall_s: float = 0.0             ## a due step that cannot complete for this long is skipped
var leg_timeout_s: float = 0.0      ## cap of a script wave's route leg in game time: not reached by its limit, it is skipped (05 s7.10)
var leg_slack_s: float = 0.0        ## leg limit = slack + factor x (leg length / slowest member's cruise speed)
var leg_factor: float = 0.0         ## see `leg_slack_s`
var presence_retry_s: float = 0.0    ## an Outpost step still without presence after this long re-issues its `order move`
var lock_s: float = 0.0              ## `human_order_lock_s` (s7.8): a human's order on a unit is left alone this long
var approach_m: float = 0.0          ## `approach:` anchors: distance from the Core toward the enemy
var toward_first_m: float = 0.0      ## `toward:` anchors: distance of the first chain step from the Core (inside its radius)
var toward_step_m: float = 0.0       ## `toward:` anchors: spacing of the next steps (inside the previous one's radius)
var core_ring_m: float = 0.0         ## `core` anchors: first ring radius
var ring_step_m: float = 0.0         ## radius growth per ring of candidates (8 per ring)
var slot_phase_rad: float = 0.0     ## candidate spiral phase per bot slot, so two bots do not mirror each other
var gap_m: float = 0.0               ## clearance kept between footprints
var outpost_ring_m: float = 0.0      ## Outpost candidates: ring spacing around the anchor (inside the 300 m presence radius)
var outpost_cover: float = 0.0       ## the home-trap Outpost site lies this share of the Outpost radius short of the trap
var move_agl_m: float = 0.0          ## altitude of an `order move` point above the site
var presence_slack_cells: float = 0.0   ## build cells kept inside the presence radius: the Commander's reach, and the margin its book-move orbit keeps (AI-51)
var scan_cap: int = 0                ## candidates examined per `resolve_site` call
var cmds_per_think: PackedInt32Array = PackedInt32Array()   ## per tier (easy, normal, hard, brutal) 05 s7.8; a mirror of the tier rows (A-182): the stand-in cap of a brain without a CommandGovernor
var dedupe_s: float = 0.0            ## AI-28 (05 s7.8): the CommandGovernor drops a repeat of an accepted command inside this long (10)


## Def id of `name` in a content `entity_index`, -1 when absent.
static func def_of(index: Dictionary, name: StringName) -> int:
	var v: int = index.get(name, -1)
	return v


## One build cell's width on the ground (m): a cube face is a quarter-turn of arc over `GRID_BUILD` cells.
static func cell_m() -> float:
	return 0.5 * PI * Sphere.PLANET_RADIUS / float(Sphere.GRID_BUILD)


## The distance from an Outpost site's ground point inside which the Commander counts a unit present: the presence radius
## less `presence_slack_cells` build cells (the sim snaps the site to its cell).
func reach_m(presence_radius_m: float) -> float:
	return presence_radius_m - presence_slack_cells * cell_m()


## 3-D distance from a book move's site to its nominal MOVE hold orbit: the orbit radius (horizontal) and `move_agl_m` (up).
func orbit_dist_m(hold_orbit_radius_m: float) -> float:
	return sqrt(hold_orbit_radius_m * hold_orbit_radius_m + move_agl_m * move_agl_m)


static func from_dict(d: Dictionary) -> BookParams:
	for k: String in KEYS:
		if not d.has(k):
			return null
	var p: BookParams = BookParams.new()
	p.book_end_s = Def.num(d["book_end_s"])
	p.max_rejects = roundi(Def.num(d["max_rejects"]))
	p.stall_s = Def.num(d["stall_s"])
	p.leg_timeout_s = Def.num(d["leg_timeout_s"])
	p.leg_slack_s = Def.num(d["leg_slack_s"])
	p.leg_factor = Def.num(d["leg_factor"])
	p.presence_retry_s = Def.num(d["presence_retry_s"])
	p.lock_s = Def.num(d["lock_s"])
	p.approach_m = Def.num(d["approach_m"])
	p.toward_first_m = Def.num(d["toward_first_m"])
	p.toward_step_m = Def.num(d["toward_step_m"])
	p.core_ring_m = Def.num(d["core_ring_m"])
	p.ring_step_m = Def.num(d["ring_step_m"])
	p.gap_m = Def.num(d["gap_m"])
	p.slot_phase_rad = Def.num(d["slot_phase_rad"])
	p.outpost_ring_m = Def.num(d["outpost_ring_m"])
	p.outpost_cover = Def.num(d["outpost_cover"])
	p.move_agl_m = Def.num(d["move_agl_m"])
	p.presence_slack_cells = Def.num(d["presence_slack_cells"])
	p.scan_cap = roundi(Def.num(d["scan_cap"]))
	p.dedupe_s = Def.num(d["dedupe_s"])
	var c: Variant = d["cmds_per_think"]
	if not (c is Array):
		return null
	var tiers: Array = c
	if tiers.size() != 4:
		return null
	for v: Variant in tiers:
		var _a: bool = p.cmds_per_think.push_back(roundi(Def.num(v)))
	if p.max_rejects < 1 or p.scan_cap < 1 or p.book_end_s <= 0.0 or p.leg_timeout_s <= 0.0 or p.leg_slack_s <= 0.0 or p.leg_factor <= 0.0:
		return null
	return p
