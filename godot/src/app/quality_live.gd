class_name QualityLive extends RefCounted
## TA-31: the per-match rows of the 03 s13 table, applied in place so a runtime downshift needs no rebuild:
## planet `K` / `MAX_DEPTH` / chunk build budget / visible chunk cap / detail range (`PlanetTierConfig` mutated,
## scheduler reconfigured, moon material parameter), entity view cap and icon band (`EntityViewConfig` shared
## with the pool), projectile pool, trails, particle quad cap. Pools and chunk slots are allocated for the tier the
## match started at and are never grown, so this only ever lowers (or restores up to) that allocation.
## Local lights are published as `QualityBudget`; the quad cap, puff ring and explosion lights land in `FrameBudget.apply` (`MatchView.apply_budget`, ART-19).


## Writes `tier` into the live configs. Any argument may be null (skipped).
static func apply(tier: QualityTierDef, t: QualityTargets) -> void:
	var raw: Dictionary = tier.raw
	var planet_cfg: PlanetTierConfig = t.planet_cfg
	var view_cfg: EntityViewConfig = t.view_cfg
	var renderer: PlanetRenderer = t.renderer
	if planet_cfg != null:
		var fresh: PlanetTierConfig = PlanetTierConfig.from_dict(raw)
		planet_cfg.tier_id = fresh.tier_id
		planet_cfg.split_k = fresh.split_k
		planet_cfg.max_depth = mini(fresh.max_depth, planet_cfg.max_depth) if renderer != null else fresh.max_depth
		planet_cfg.builds_per_frame = fresh.builds_per_frame
		planet_cfg.build_ms_cap = fresh.build_ms_cap
		planet_cfg.visible_chunks_cap = fresh.visible_chunks_cap
		planet_cfg.starvation_frames = fresh.starvation_frames
		planet_cfg.detail_range_m = fresh.detail_range_m
		if renderer != null:
			renderer.scheduler.configure(planet_cfg)
			if renderer.material is ShaderMaterial:
				(renderer.material as ShaderMaterial).set_shader_parameter(&"detail_range_m", planet_cfg.detail_range_m)
	if view_cfg != null:
		var v: EntityViewConfig = EntityViewConfig.from_dict(raw)
		view_cfg.tier_id = v.tier_id
		view_cfg.view_cap = v.view_cap
		view_cfg.icon_band_start_m = v.icon_band_start_m
		view_cfg.projectile_pool = v.projectile_pool
		view_cfg.trails_enabled = v.trails_enabled
		view_cfg.trail_segments = v.trail_segments
	var c: EntityViewConfig = EntityViewConfig.from_dict(raw)
	if t.projectiles != null:
		t.projectiles.limit_total(c.projectile_pool)
	if t.trails != null:
		t.trails.limit_capacity(c.trail_segments if c.trails_enabled else 0)
	if t.vfx_pool != null:
		t.vfx_pool.quad_cap = roundi(Def.num(raw.get("particle_quads_cap", t.vfx_pool.quad_cap)))

