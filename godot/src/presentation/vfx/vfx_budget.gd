class_name VfxBudget
extends RefCounted
## Live-effect caps and particle-quad costs of the 07 s6 table (ART-16). The per-id cap is the "Cap (live)" column;
## quads is what one live effect counts against the tier's `particle_quads_cap` (500 / 1,000 / 2,000, 07 s6 tier
## scaling): GPU bursts count their quad number, mesh effects count their crossed quads. Ids not listed cap at
## `DEFAULT_CAP` and cost one quad. Presentation data of 07, not sim constants. All static.

const DEFAULT_CAP: int = 8

## id -> [live cap, quads per effect]
const TABLE: Dictionary = {
	&"vfx_exhaust_cone": [24, 1],
	&"vfx_exhaust_burst": [24, 12],
	&"vfx_muzzle_flash": [32, 2],
	&"vfx_tracer": [32, 2],
	&"vfx_hit_spark": [32, 6],
	&"vfx_smoke_trail": [32, 1],   # 07 s6 says 300 (the ART-17 puff pool owns that cap)
	&"vfx_rocket_flame": [32, 2],
	&"vfx_flak_burst": [16, 8],
	&"vfx_rail_beam": [4, 2],
	&"vfx_bomb_impact_s": [8, 25],
	&"vfx_bomb_impact_l": [3, 49],
	&"vfx_debris": [200, 1],   # unused here: DebrisPool is not charged to the quad budget
	&"vfx_explosion_ship": [6, 24],
	&"vfx_explosion_structure": [3, 48],
	&"vfx_explosion_reactor": [1, 48],
	&"vfx_shield_dome": [8, 1],
	&"vfx_shield_hit": [8, 6],
	&"vfx_dock_beam": [8, 1],
	&"vfx_build_scaffold": [60, 1],
	&"vfx_possess_pulse": [2, 1],
	&"vfx_alert_ring": [8, 1],
	&"vfx_dust_plume": [20, 8],
	&"vfx_ice_steam": [10, 6],
	&"vfx_tether": [8, 1],
	&"vfx_wreck_smoke": [10, 1],
	&"vfx_spawn_in": [8, 1],
}


## Live cap of an effect id.
static func cap(id: StringName) -> int:
	if not TABLE.has(id):
		return DEFAULT_CAP
	var row: Array = TABLE[id]
	var v: int = row[0]
	return v


## Particle quads one live effect of `id` counts against the tier cap.
static func quads(id: StringName) -> int:
	if not TABLE.has(id):
		return 1
	var row: Array = TABLE[id]
	var v: int = row[1]
	return v
