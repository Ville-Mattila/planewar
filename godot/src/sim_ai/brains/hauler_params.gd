class_name HaulerParams extends RefCounted
## The Hauler brain's numbers (05 s6.5, AI-15): the `hauler` block of `ap_hauler` (all keys required, no default in
## code: ADR-09), `tow_scan_m` / `tow_enemy_clear_m` from the same def, the Hauler def (hold, loaded cruise), the sim's
## reach distances (`economy.json` `salvage_hook_m`, `salvage_deliver_m`) and the structure tables by def id (Extractor =
## `buffer_ice` > 0, Refinery = `docks` > 0 with its `pipe_radius_m`, the open pad = `capture_s` > 0). Read-only after
## `from_content`; null on a missing key or def.

const KEYS: PackedStringArray = ["ferry_min_buffer01", "ferry_pick_buffer01", "eta_scale_s", "point_radius_m", "touch_tol_m",
	"reach_frac", "tow_climb_agl_m", "capture_hp_drop", "hook_hover_frac", "hand_over_frac", "fast_cap_mult", "ramp_gain", "level_off_frac", "stage_launch_frac", "lock_frac", "hold_band_m", "lane_clear_m", "around_frac", "hand_agl_mult"]
const KEY_LIFE_MARGIN: String = "tow_life_margin_s"   ## optional (R0 A-186.2); absent: 0.0, no margin

var min_buffer01: float = 0.0     ## an Extractor below this share of the hold is not worth a trip
var pick_buffer01: float = 0.0    ## 05 s6.5 FERRY_PICK: the share of the hold that makes an Extractor a candidate
var eta_scale_s: float = 0.0
var point_radius: float = 0.0     ## the stand-in pad radius of a point landing
var touch_tol: float = 0.0
var reach_frac: float = 0.0
var tow_agl: float = 0.0          ## the loaded tow's cruise band
var capture_hp_drop: float = 0.0
var tow_scan: float = 0.0         ## 05 s4.4 tow_scan_m
var tow_clear: float = 0.0        ## 05 s4.4 tow_enemy_clear_m
var deliver_m: float = 0.0        ## economy.json salvage_deliver_m: the sim's load / unload / delivery reach beyond the structure radius
var life_margin_s: float = 0.0   ## R0 A-186.2: a wreck is skipped when its remaining life is shorter than the approach + the tow + this
var hover_m: float = 0.0          ## the TOW attach hover height above the wreck: `hook_hover_frac` x salvage_hook_m
var hand_over_frac: float = 0.0   ## the approach leg hands over to the landing law inside this share of `transition_dist_m`
var fast_cap_mult: float = 0.0    ## a ship faster than this x `transition_speed_cap_mps` at the hand-over goes round again
var ramp_gain: float = 0.0        ## the speed ramp to the approach speed: k = (d - transition_dist_m) x ramp_gain / gate_dist_m
var level_off_frac: float = 0.0   ## the glide slope levels off at the floor height inside this share of `gate_dist_m`
var stage_launch_frac: float = 0.0   ## a stage leg flying faster than this share of `launch_max_speed` is not a fresh takeoff
var lock_frac: float = 0.0        ## the low-layer lock distance: this x `gate_dist_m` from the structure (HaulerLane)
var hold_band_m: float = 0.0      ## the hold ring of a Hauler waiting for the lock: radial tolerance of the circle (m)
var lane_clear_m: float = 0.0     ## no other holder's point within this of a new approach lane (m)
var around_frac: float = 0.0     ## an abandoned final leg flies away to this x `gate_dist_m` and starts again
var hand_agl_mult: float = 0.0   ## the hand-over to L4 is taken from at most this x the landing floor height AGL
var hook_m: float = 0.0           ## economy.json salvage_hook_m
var cargo_cap: float = 0.0        ## ShipDef.cargo_ice
var v_loaded: float = 0.0         ## ShipDef.v_cruise_loaded
var extractor: PackedByteArray = PackedByteArray()      ## by def id: 1 for a structure with buffer_ice > 0
var refinery: PackedByteArray = PackedByteArray()       ## by def id: 1 for a structure with docks > 0
var open_pad: PackedByteArray = PackedByteArray()       ## by def id: 1 for a structure with capture_s > 0
var pipe_m: PackedFloat32Array = PackedFloat32Array()   ## by def id: pipe_radius_m of a Refinery


static func from_content(c: ContentSet, ap: Dictionary, def: ShipDef) -> HaulerParams:
	var b: Dictionary = DartParams.block(ap, "hauler")
	for k: String in KEYS:
		if not (b.get(k) is float or b.get(k) is int):
			return null
	if c.economy == null or def.cargo_ice <= 0 or def.tow_slots <= 0 or not def.captures or def.v_cruise_loaded <= 0.0:
		return null
	var p: HaulerParams = HaulerParams.new()
	p.min_buffer01 = TargetParams.num(b, KEYS[0], 0.0)
	p.pick_buffer01 = TargetParams.num(b, KEYS[1], 0.0)
	p.eta_scale_s = TargetParams.num(b, KEYS[2], 0.0)
	p.point_radius = TargetParams.num(b, KEYS[3], 0.0)
	p.touch_tol = TargetParams.num(b, KEYS[4], 0.0)
	p.reach_frac = TargetParams.num(b, KEYS[5], 0.0)
	p.tow_agl = TargetParams.num(b, KEYS[6], 0.0)
	p.capture_hp_drop = TargetParams.num(b, KEYS[7], 0.0)
	p.tow_scan = TargetParams.num(ap, "tow_scan_m", 0.0)
	p.tow_clear = TargetParams.num(ap, "tow_enemy_clear_m", 0.0)
	p.deliver_m = c.economy.salvage_deliver_m
	p.hook_m = c.economy.salvage_hook_m
	p.hover_m = p.hook_m * TargetParams.num(b, KEYS[8], 0.0)
	p.life_margin_s = TargetParams.num(b, KEY_LIFE_MARGIN, 0.0)
	p.hand_over_frac = TargetParams.num(b, KEYS[9], 0.0)
	p.fast_cap_mult = TargetParams.num(b, KEYS[10], 0.0)
	p.ramp_gain = TargetParams.num(b, KEYS[11], 0.0)
	p.level_off_frac = TargetParams.num(b, KEYS[12], 0.0)
	p.stage_launch_frac = TargetParams.num(b, KEYS[13], 0.0)
	p.lock_frac = TargetParams.num(b, KEYS[14], 0.0)
	p.hold_band_m = TargetParams.num(b, KEYS[15], 0.0)
	p.lane_clear_m = TargetParams.num(b, KEYS[16], 0.0)
	p.around_frac = TargetParams.num(b, KEYS[17], 0.0)
	p.hand_agl_mult = TargetParams.num(b, KEYS[18], 0.0)
	p.cargo_cap = float(def.cargo_ice)
	p.v_loaded = def.v_cruise_loaded
	if p.eta_scale_s <= 0.0 or p.point_radius <= 0.0 or p.tow_scan <= 0.0 or p.tow_clear <= 0.0 or p.deliver_m <= 0.0 or p.lock_frac <= 0.0 or p.hold_band_m <= 0.0 or p.lane_clear_m <= 0.0 or p.around_frac <= 0.0 or p.hand_agl_mult < 1.0:
		return null
	var n: int = DefRanges.END
	var _r: int = p.extractor.resize(n) | p.refinery.resize(n) | p.open_pad.resize(n) | p.pipe_m.resize(n)
	p.extractor.fill(0)
	p.refinery.fill(0)
	p.open_pad.fill(0)
	p.pipe_m.fill(0.0)
	for sd: StructureDef in c.structures:
		var d: int = c.entity_index.get(sd.id, -1)
		if d < 0 or d >= n:
			continue
		p.extractor[d] = 1 if sd.buffer_ice > 0 else 0
		p.refinery[d] = 1 if sd.docks > 0 else 0
		p.open_pad[d] = 1 if sd.capture_s > 0.0 else 0
		p.pipe_m[d] = sd.pipe_radius_m
	return p


## True when `view` entity `id` is a finished, living structure of the team of `me` whose def is flagged in `table`.
func friendly(table: PackedByteArray, id: int, me: int, view: SimView) -> bool:
	var d: int = view.def_id(id)
	return d >= 0 and d < table.size() and table[d] == 1 and view.alive(id) and view.team(id) == view.team(me) \
		and (view.flags(id) & EntityStore.F_BUILDING) == 0
