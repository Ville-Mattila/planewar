class_name FrameBudget
extends RefCounted
## ART-19: the 07 s5.3 mobile reference scene as a triangle sum per tier, and the tier knobs of 07 s6 that the art side
## owns (explosion lights, puff cap, particle quads) applied to the live presentation nodes. Pure statics; the app
## calls `apply` with `QualityTierDef.raw` whenever a tier is built or changes.

const TERRAIN_CHUNK_TRIS: int = 2048
const LOD0_UNITS: int = 20
const LOD0_TRIS: int = 700
const LOD1_UNITS: int = 60
const LOD1_TRIS: int = 320
const FAR_UNITS: int = 70
const FAR_TRIS: int = 48
const STRUCTURE_TRIS: int = 36000
const PROP_TRIS: int = 40000
const PROJECTILE_DEBRIS_TRIS: int = 5000
const TRIS_PER_QUAD: int = 2
const MOBILE_TRI_LIMIT: int = 305000


## Triangles of the 07 s5.3 scene under a `quality_tiers.json` row: terrain at `visible_chunks_cap`, units, structures,
## props, projectiles and debris, particles at `particle_quads_cap`. Node count is the 200 cap (`entity_views_cap`),
## beyond which units are Far instances (already inside the 70 x 48 term).
static func triangle_sum(raw: Dictionary) -> int:
	var chunks: int = roundi(Def.num(raw.get("visible_chunks_cap", 0)))
	var quads: int = roundi(Def.num(raw.get("particle_quads_cap", 0)))
	var units: int = LOD0_UNITS * LOD0_TRIS + LOD1_UNITS * LOD1_TRIS + FAR_UNITS * FAR_TRIS
	return chunks * TERRAIN_CHUNK_TRIS + units + STRUCTURE_TRIS + PROP_TRIS + PROJECTILE_DEBRIS_TRIS + quads * TRIS_PER_QUAD


## The tier's `puff_cap` from quality_tiers.json (the only source); a row without it is a content error: 0 and an error
## (`apply` then leaves the pool's ring size alone).
static func puff_cap(raw: Dictionary) -> int:
	if not raw.has("puff_cap"):
		push_error("FrameBudget: quality tier row has no puff_cap")
		return 0
	return roundi(Def.num(raw["puff_cap"]))


## Writes the art-side knobs of `raw` into the live nodes; any argument may be null.
static func apply(raw: Dictionary, pool: VfxPool, puffs: SmokePuffPool, lights: ExplosionLights) -> void:
	if pool != null:
		pool.quad_cap = roundi(Def.num(raw.get("particle_quads_cap", pool.quad_cap)))
	if puffs != null and puffs.capacity > 0:
		var cap: int = puff_cap(raw)
		if cap > 0:
			puffs.set_live_cap(cap)
	if lights != null:
		lights.set_cap(roundi(Def.num(raw.get("explosion_lights", 0))))
