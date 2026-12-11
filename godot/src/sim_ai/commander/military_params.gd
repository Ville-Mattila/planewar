class_name MilitaryParams extends RefCounted
## The military manager's constants (05 s7.6, s7.8; AI-27): the `military` block of `bot_profiles.json` plus per-def
## tables built once from the content (strength, raid weight, the raid / siege / muster classes). Session configuration;
## `from_dict` is null when a key is missing, has the wrong type or names a def the content lacks. Seconds become ticks.

const KEYS: PackedStringArray = ["raid_period_s", "siege_period_s", "concurrent_squads", "raid_classes", "siege_classes",
		"raid_targets", "core_value", "core_pref_mult", "public_value_mult", "stale_s", "stale_mult", "strength_cap_dps",
		"raid_strength_mult", "siege_strength_mult", "exposure_strength_mult", "unknown_defence_dps", "raid_min_members",
		"raid_max_members", "siege_min_members", "siege_max_members", "rally_m", "rally_max_m", "rally_step_m",
		"sensor_margin_m", "deck_agl_m", "siege_agl_m", "form_radius_m", "form_ready_frac", "form_timeout_s",
		"ingress_timeout_s", "strike_radius_m", "strike_timeout_s", "egress_timeout_s", "abort_loss_frac", "abort_risk_mult",
		"abort_risk_floor_dps", "min_fuel01", "min_hp01", "candidates", "defence_radius_m", "defence_ratio",
		"defence_period_s", "muster", "muster_period_s", "muster_reserve_ore", "muster_queue_max", "reach_frac", "search_s", "siege_hold_s"]

var raid_period: PackedInt32Array = PackedInt32Array()     ## ticks, per tier (easy, normal, hard, brutal)
var siege_period: PackedInt32Array = PackedInt32Array()
var concurrent: PackedInt32Array = PackedInt32Array()      ## squads per bot, per tier
var core_value: float = 0.0
var core_pref_mult: float = 0.0
var public_value_mult: float = 0.0
var stale_ticks: int = 0
var stale_mult: float = 0.0
var raid_mult: float = 0.0
var siege_mult: float = 0.0
var exposure_mult: float = 0.0
var unknown_defence: float = 0.0
var raid_min: int = 0
var raid_max: int = 0
var siege_min: int = 0
var siege_max: int = 0
var rally_m: float = 0.0
var rally_max_m: float = 0.0
var rally_step_m: float = 0.0
var sensor_margin_m: float = 0.0
var deck_agl_m: float = 0.0
var siege_agl_m: float = 0.0
var form_radius_m: float = 0.0
var form_ready_frac: float = 0.0
var form_ticks: int = 0
var siege_hold_ticks: int = 0         ## a due siege short of units holds the raids this long
var search_ticks: int = 0             ## STRIKE on a bare point (nothing known there): look this long
var ingress_ticks: int = 0
var strike_radius_m: float = 0.0
var strike_ticks: int = 0
var egress_ticks: int = 0
var abort_loss_frac: float = 0.0
var abort_risk_mult: float = 0.0
var abort_risk_floor: float = 0.0
var min_fuel01: float = 0.0
var min_hp01: float = 0.0
var candidates: int = 0
var defence_radius_m: float = 0.0
var defence_ratio: float = 0.0
var defence_ticks: int = 0
var muster_ticks: int = 0
var muster_reserve_ore: float = 0.0
var muster_queue_max: int = 0
var core_def: int = -1
## Per def id (DefRanges.END): strength (DPS, capped), raid target weight, class bits (CLS_*), muster target count,
## Ore value (cost), the factory def (`produced_at`, -1 none).
var strength: PackedFloat32Array = PackedFloat32Array()
var raid_w: PackedFloat32Array = PackedFloat32Array()
var cls: PackedByteArray = PackedByteArray()
var muster_n: PackedInt32Array = PackedInt32Array()
var value: PackedFloat32Array = PackedFloat32Array()
var factory: PackedInt32Array = PackedInt32Array()
var reach: PackedFloat32Array = PackedFloat32Array()       ## ship def: one-way range (m) = v_cruise x fuel_s x reach_frac / 2
var muster_defs: PackedInt32Array = PackedInt32Array()     ## the muster block's defs in def id order (empty: no muster)

const CLS_RAID: int = 1
const CLS_SIEGE: int = 2
const CLS_ESCORT: int = 4      ## accepts ESCORT (order_rules allowed_kinds): flies as an escort in INGRESS
const CLS_FIGHTER: int = 8     ## a gun ship (no bomb primary): attacks defenders in a siege STRIKE


static func from_dict(d: Dictionary, c: ContentSet, tick_hz: int) -> MilitaryParams:
	for k: String in KEYS:
		if not d.has(k):
			return null
	var p: MilitaryParams = MilitaryParams.new()
	var hz: float = float(tick_hz)
	if not (p._tiers(d, hz) and p._tables(d, c)):
		return null
	p.core_value = Def.num(d["core_value"])
	p.core_pref_mult = Def.num(d["core_pref_mult"])
	p.public_value_mult = Def.num(d["public_value_mult"])
	p.stale_ticks = roundi(Def.num(d["stale_s"]) * hz)
	p.stale_mult = Def.num(d["stale_mult"])
	p.raid_mult = Def.num(d["raid_strength_mult"])
	p.siege_mult = Def.num(d["siege_strength_mult"])
	p.exposure_mult = Def.num(d["exposure_strength_mult"])
	p.unknown_defence = Def.num(d["unknown_defence_dps"])
	p.raid_min = roundi(Def.num(d["raid_min_members"]))
	p.raid_max = roundi(Def.num(d["raid_max_members"]))
	p.siege_min = roundi(Def.num(d["siege_min_members"]))
	p.siege_max = roundi(Def.num(d["siege_max_members"]))
	p._geometry(d, hz)
	p.candidates = roundi(Def.num(d["candidates"]))
	p.muster_ticks = roundi(Def.num(d["muster_period_s"]) * hz)
	p.muster_reserve_ore = Def.num(d["muster_reserve_ore"])
	p.muster_queue_max = roundi(Def.num(d["muster_queue_max"]))
	var ok: bool = p.raid_min >= 1 and p.raid_max >= p.raid_min and p.siege_min >= 1 and p.siege_max >= p.siege_min
	ok = ok and p.candidates >= 1 and p.rally_max_m >= p.rally_m and p.rally_step_m > 0.0 and p.muster_ticks > 0
	return p if ok and p.siege_max <= Squad.MAX_MEMBERS and p.raid_max <= Squad.MAX_MEMBERS else null


func _geometry(d: Dictionary, hz: float) -> void:
	rally_m = Def.num(d["rally_m"])
	rally_max_m = Def.num(d["rally_max_m"])
	rally_step_m = Def.num(d["rally_step_m"])
	sensor_margin_m = Def.num(d["sensor_margin_m"])
	deck_agl_m = Def.num(d["deck_agl_m"])
	siege_agl_m = Def.num(d["siege_agl_m"])
	form_radius_m = Def.num(d["form_radius_m"])
	form_ready_frac = Def.num(d["form_ready_frac"])
	form_ticks = roundi(Def.num(d["form_timeout_s"]) * hz)
	ingress_ticks = roundi(Def.num(d["ingress_timeout_s"]) * hz)
	strike_radius_m = Def.num(d["strike_radius_m"])
	strike_ticks = roundi(Def.num(d["strike_timeout_s"]) * hz)
	search_ticks = roundi(Def.num(d["search_s"]) * hz)
	siege_hold_ticks = roundi(Def.num(d["siege_hold_s"]) * hz)
	egress_ticks = roundi(Def.num(d["egress_timeout_s"]) * hz)
	abort_loss_frac = Def.num(d["abort_loss_frac"])
	abort_risk_mult = Def.num(d["abort_risk_mult"])
	abort_risk_floor = Def.num(d["abort_risk_floor_dps"])
	min_fuel01 = Def.num(d["min_fuel01"])
	min_hp01 = Def.num(d["min_hp01"])
	defence_radius_m = Def.num(d["defence_radius_m"])
	defence_ratio = Def.num(d["defence_ratio"])
	defence_ticks = roundi(Def.num(d["defence_period_s"]) * hz)


# The three per-tier arrays (4 entries each); periods in ticks (at least 1).
func _tiers(d: Dictionary, hz: float) -> bool:
	for key: String in ["raid_period_s", "siege_period_s", "concurrent_squads"]:
		var v: Variant = d[key]
		var arr: Array = v if v is Array else []
		if arr.size() != 4:
			return false
		for x: Variant in arr:
			var f: float = Def.num(x)
			if key == "concurrent_squads":
				var _a: bool = concurrent.push_back(roundi(f))
			elif key == "raid_period_s":
				var _b: bool = raid_period.push_back(maxi(1, roundi(f * hz)))
			else:
				var _c: bool = siege_period.push_back(maxi(1, roundi(f * hz)))
	return true


# Per-def tables from the content and the class lists of the block.
func _tables(d: Dictionary, c: ContentSet) -> bool:
	var n: int = DefRanges.END
	var _r: Array[int] = [strength.resize(n), raid_w.resize(n), cls.resize(n), muster_n.resize(n), value.resize(n), factory.resize(n), reach.resize(n)]
	reach.fill(0.0)
	var rf: float = Def.num(d["reach_frac"])
	strength.fill(0.0)
	raid_w.fill(0.0)
	cls.fill(0)
	muster_n.fill(0)
	value.fill(0.0)
	factory.fill(-1)
	core_def = BookParams.def_of(c.entity_index, &"core")
	var cap: float = Def.num(d["strength_cap_dps"])
	var escorts: Array = _allowed(c, "escort")
	for sh: ShipDef in c.ships:
		var w: WeaponDef = _weapon(c, sh.primary_weapon)
		strength[sh.def_id] = minf(ThreatParams.sustained_dps(w), cap)
		value[sh.def_id] = float(sh.cost_ore)
		factory[sh.def_id] = BookParams.def_of(c.entity_index, sh.produced_at)
		reach[sh.def_id] = sh.v_cruise * sh.fuel_s * rf * 0.5
		cls[sh.def_id] |= (CLS_ESCORT if escorts.has(str(sh.id)) else 0) | (CLS_FIGHTER if w != null and w.kind != &"bomb" else 0)
	for g: GroundUnitDef in c.ground_units:
		value[g.def_id] = float(g.cost_ore)
	for s: StructureDef in c.structures:
		value[s.def_id] = float(s.cost_ore)
	return _classes(d["raid_classes"], c, CLS_RAID) and _classes(d["siege_classes"], c, CLS_SIEGE) and _weights(d, c)


func _classes(v: Variant, c: ContentSet, bit: int) -> bool:
	var arr: Array = v if v is Array else []
	if arr.is_empty():
		return false
	for x: Variant in arr:
		var id: int = BookParams.def_of(c.entity_index, StringName(str(x)))
		if id < 0 or DefRanges.kind_of(id) != DefRanges.K_SHIP:
			return false
		cls[id] |= bit
	return true


func _weights(d: Dictionary, c: ContentSet) -> bool:
	var rt: Dictionary = TargetParams.dict_of(d, "raid_targets")
	var mu: Dictionary = TargetParams.dict_of(d, "muster")      # R0 A-184: {} is valid and inert (AI-26 empties it)
	if rt.is_empty() or not (d.get("muster") is Dictionary):
		return false
	for k: Variant in rt.keys():
		var id: int = BookParams.def_of(c.entity_index, StringName(str(k)))
		if id < 0:
			return false
		raid_w[id] = Def.num(rt[k])
	for k: Variant in mu.keys():
		var id2: int = BookParams.def_of(c.entity_index, StringName(str(k)))
		if id2 < 0 or DefRanges.kind_of(id2) != DefRanges.K_SHIP:
			return false
		muster_n[id2] = roundi(Def.num(mu[k]))
		var _a: bool = muster_defs.push_back(id2)
	muster_defs.sort()                                           # def order: ties never hang on the file's key order
	return true


static func _allowed(c: ContentSet, kind: String) -> Array:
	var out: Array = []
	if c.order_rules == null:
		return out
	var allowed: Dictionary = TargetParams.dict_of(c.order_rules.raw, "allowed_kinds")
	for k: Variant in allowed.keys():
		var kv: Variant = allowed[k]
		var kinds: Array = kv if kv is Array else []
		if kinds.has(kind):
			out.append(str(k))
	return out


static func _weapon(c: ContentSet, id: StringName) -> WeaponDef:
	if id == &"":
		return null
	for w: WeaponDef in c.weapons:
		if w.id == id:
			return w
	return null


## Ticks between raid plans / siege plans and the squad cap of `tier` (clamped to the table).
func raid_every(tier: int) -> int:
	return raid_period[clampi(tier, 0, 3)]


func siege_every(tier: int) -> int:
	return siege_period[clampi(tier, 0, 3)]


func squads_of(tier: int) -> int:
	return concurrent[clampi(tier, 0, 3)]
