class_name EconomyParams extends RefCounted
## The reactive economy's constants (05 s7.5, s7.5.1; AI-25): the `economy` block of `bot_profiles.json` plus the def
## ids it names, resolved once against the content. Session configuration; `from_dict` is null when a key is missing, a
## value is out of range or a def name is unknown. Seconds become ticks. No literal of this lane's behaviour lives in code.

const KEYS: PackedStringArray = ["harvesters_per_field", "harvesters_extra", "harvesters_max", "field_served_m",
		"ice_low", "ice_burn_per_docked_s", "trap_reach_m", "pylon_gap_m", "power_low", "power_stop",
		"solar_min_factor", "reactor_core_min_m", "reactor_anchor_m", "storage_full_frac", "storage_full_s",
		"expand_field_frac", "expand_units", "expand_timeout_s", "ships_per_pad", "max_sites", "roster_reserve_ore", "max_rejects",
		"reject_cool_s", "tower_pressure", "tower_cooldown_s", "tower_fan", "tower_r_min_m", "tower_r_max_m",
		"tower_rings", "attack_memory_s", "attack_radius_m", "w_attack", "w_base", "value_w", "value_per_ore",
		"supply_bonus", "supply_malus", "overlap_w", "low_agl_m", "high_agl_m", "tower_low", "tower_high",
		"tower_missile", "missile_seen", "hangar_seen", "roster_queue_max", "pole_after_s", "pole_hold_m", "pole_hold_frac", "pole_fuel01"]

var harvesters_per_field: int = 0    ## Harvesters per Ore Field a finished own Refinery serves (05 s7.5: 2)
var harvesters_extra: int = 0        ## plus this many (1)
var harvesters_max: int = 0          ## never more (8)
var field_served_m: float = 0.0      ## a Refinery this close to a field's centre serves it
var ice_low: float = 0.0             ## Ice below this is a deficit (300)
var ice_burn_per_docked_s: float = 0.0   ## sortie burn estimate per docked ship (2 Ice/s)
var trap_reach_m: float = 0.0        ## Cold Traps farther than this from the Core are not considered
var pylon_gap_m: float = 0.0         ## a Pylon chain step is tried while the trap lies at most this far beyond a radius
var power_low: float = 0.0           ## projected supply / demand below this builds power (1.1)
var power_stop: float = 0.0          ## at or above this no power build (1.6)
var solar_min_factor: float = 0.0    ## the day-side rule: a Solar Array site's solar factor at least this
var reactor_core_min_m: float = 0.0  ## a Reactor stays at least this far from every own Core (300)
var reactor_anchor_m: float = 0.0    ## the Reactor anchor: this far from the Core, away from the enemy
var storage_full_frac: float = 0.0   ## Ore or Ice at this share of the cap ...
var storage_full_ticks: int = 0      ## ... for this long builds a Refinery (30 s)
var expand_field_frac: float = 0.0   ## home fields below this share of their capacity trigger the Expansion rule (0.3)
var expand_units: PackedInt32Array = PackedInt32Array()   ## the classes an Expansion `order move` picks from (no book pair)
var expand_ticks: int = 0            ## an Expansion job that has not placed its Outpost by then is dropped
var ships_per_pad: int = 0           ## one Pad per this many ships (4)
var max_sites: int = 0               ## reactive builds wait while this many own sites are assembling
var roster_reserve_ore: float = 0.0  ## an Expansion start leaves this much free Ore after its cost (the roster's share)
var roster_queue_max: int = 0        ## AI-26: the production manager keeps at most this many items in a factory's queue (2)
var pole_after_ticks: int = 0        ## AI-26: the pole Outpost rule waits for this time (540 s) ...
var pole_hold_frac: float = 0.0      ## ... and for the team to hold this share of its half's Ore Fields (0.5) ...
var pole_fuel01: float = 0.0        ## the pole trip's unit has at least this fuel01 (0.9: the way there and the RTB reserve for the way back)
var pole_hold_m: float = 0.0         ## ... a field is held by a finished own Refinery or Outpost this close to its centre (1,000 m)
var max_rejects: int = 0             ## REJECTED_PLACEMENT answers that rest a rule
var reject_cool_ticks: int = 0       ## ... for this long
var tower_pressure: float = 0.0      ## TowerPlacer trigger: hottest own cell pressure / defence above this (0.6)
var tower_cooldown_ticks: int = 0    ## no second tower trigger for this long after a tower is placed
var tower_fan: int = 0               ## candidate directions around the protected asset (9)
var tower_r_min_m: float = 0.0       ## candidate radii from the asset: r_min .. r_max (150 .. 350 m) ...
var tower_r_max_m: float = 0.0
var tower_rings: int = 0             ## ... in this many rings
var attack_memory_ticks: int = 0     ## recent attack bearings are kept this long (60 s)
var attack_radius_m: float = 0.0     ## an enemy ship this close to an own Core / Outpost is an attacker
var w_attack: float = 0.0            ## weight of one recent attack bearing
var w_base: float = 0.0              ## weight of the bearing to the nearest enemy base
var value_w: float = 0.0             ## 0.5 x protected value in range / value_per_ore (05 s7.5.1)
var value_per_ore: float = 0.0
var supply_bonus: float = 0.0        ## + 0.3 inside a supply radius ...
var supply_malus: float = 0.0        ## ... else - 1.0
var overlap_w: float = 0.0           ## - 0.5 x overlap with same-type tower envelopes
var low_agl_m: float = 0.0           ## attackers mostly below this AGL: the low tower ...
var high_agl_m: float = 0.0          ## ... mostly above this: the high tower
var tower_low: int = -1              ## autocannon_turret
var tower_high: int = -1             ## flak_battery
var tower_missile: int = -1          ## missile_tower: when an enemy of `missile_seen` was seen
var missile_seen: PackedInt32Array = PackedInt32Array()   ## bomber, hauler
var hangar_seen: PackedInt32Array = PackedInt32Array()    ## bomber: the Pads rule builds a Hangar instead once one was seen


static func from_dict(d: Dictionary, c: ContentSet, tick_hz: int) -> EconomyParams:
	for k: String in KEYS:
		if not d.has(k):
			return null
	var p: EconomyParams = EconomyParams.new()
	var hz: float = float(tick_hz)
	p.harvesters_per_field = roundi(Def.num(d["harvesters_per_field"]))
	p.harvesters_extra = roundi(Def.num(d["harvesters_extra"]))
	p.harvesters_max = roundi(Def.num(d["harvesters_max"]))
	p.field_served_m = Def.num(d["field_served_m"])
	p.ice_low = Def.num(d["ice_low"])
	p.ice_burn_per_docked_s = Def.num(d["ice_burn_per_docked_s"])
	p.trap_reach_m = Def.num(d["trap_reach_m"])
	p.pylon_gap_m = Def.num(d["pylon_gap_m"])
	p.power_low = Def.num(d["power_low"])
	p.power_stop = Def.num(d["power_stop"])
	p.solar_min_factor = Def.num(d["solar_min_factor"])
	p.reactor_core_min_m = Def.num(d["reactor_core_min_m"])
	p.reactor_anchor_m = Def.num(d["reactor_anchor_m"])
	p.storage_full_frac = Def.num(d["storage_full_frac"])
	p.storage_full_ticks = roundi(Def.num(d["storage_full_s"]) * hz)
	p.expand_field_frac = Def.num(d["expand_field_frac"])
	p.expand_ticks = roundi(Def.num(d["expand_timeout_s"]) * hz)
	p.ships_per_pad = roundi(Def.num(d["ships_per_pad"]))
	p.max_sites = roundi(Def.num(d["max_sites"]))
	p.roster_reserve_ore = Def.num(d["roster_reserve_ore"])
	p.roster_queue_max = roundi(Def.num(d["roster_queue_max"]))
	p.pole_after_ticks = roundi(Def.num(d["pole_after_s"]) * hz)
	p.pole_hold_frac = Def.num(d["pole_hold_frac"])
	p.pole_hold_m = Def.num(d["pole_hold_m"])
	p.pole_fuel01 = Def.num(d["pole_fuel01"])
	p.max_rejects = roundi(Def.num(d["max_rejects"]))
	p.reject_cool_ticks = roundi(Def.num(d["reject_cool_s"]) * hz)
	if not (p._towers(d, hz) and p._defs(d, c)):
		return null
	return p if p._valid() else null


func _towers(d: Dictionary, hz: float) -> bool:
	tower_pressure = Def.num(d["tower_pressure"])
	tower_cooldown_ticks = roundi(Def.num(d["tower_cooldown_s"]) * hz)
	tower_fan = roundi(Def.num(d["tower_fan"]))
	tower_r_min_m = Def.num(d["tower_r_min_m"])
	tower_r_max_m = Def.num(d["tower_r_max_m"])
	tower_rings = roundi(Def.num(d["tower_rings"]))
	attack_memory_ticks = roundi(Def.num(d["attack_memory_s"]) * hz)
	attack_radius_m = Def.num(d["attack_radius_m"])
	w_attack = Def.num(d["w_attack"])
	w_base = Def.num(d["w_base"])
	value_w = Def.num(d["value_w"])
	value_per_ore = Def.num(d["value_per_ore"])
	supply_bonus = Def.num(d["supply_bonus"])
	supply_malus = Def.num(d["supply_malus"])
	overlap_w = Def.num(d["overlap_w"])
	low_agl_m = Def.num(d["low_agl_m"])
	high_agl_m = Def.num(d["high_agl_m"])
	return tower_fan >= 1 and tower_rings >= 1 and tower_r_max_m >= tower_r_min_m and value_per_ore > 0.0


func _defs(d: Dictionary, c: ContentSet) -> bool:
	var ix: Dictionary = c.entity_index
	tower_low = BookParams.def_of(ix, StringName(str(d["tower_low"])))
	tower_high = BookParams.def_of(ix, StringName(str(d["tower_high"])))
	tower_missile = BookParams.def_of(ix, StringName(str(d["tower_missile"])))
	expand_units = _list(d["expand_units"], ix)
	missile_seen = _list(d["missile_seen"], ix)
	hangar_seen = _list(d["hangar_seen"], ix)
	return tower_low >= 0 and tower_high >= 0 and tower_missile >= 0 and not expand_units.is_empty()


func _valid() -> bool:
	var ok: bool = harvesters_max >= 1 and harvesters_per_field >= 0 and ships_per_pad >= 1 and max_sites >= 1 and roster_reserve_ore >= 0.0
	ok = ok and max_rejects >= 1 and power_low > 0.0 and power_stop >= power_low
	ok = ok and roster_queue_max >= 1 and pole_after_ticks >= 0 and pole_hold_frac >= 0.0 and pole_hold_m > 0.0 and pole_fuel01 >= 0.0 and pole_fuel01 <= 1.0
	return ok and storage_full_frac > 0.0 and expand_ticks > 0 and not missile_seen.has(-1) and not hangar_seen.has(-1) \
			and not expand_units.has(-1)


# Def ids of a list of names; a -1 entry marks an unknown name (`_valid` refuses it); empty for a non-list.
static func _list(v: Variant, ix: Dictionary) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	var a: Array = v if v is Array else []
	for x: Variant in a:
		var _r: bool = out.push_back(BookParams.def_of(ix, StringName(str(x))))
	return out
