class_name QualityTargets extends RefCounted
## TA-31: the live per-match objects a tier is written into (see `QualityLive`). `MatchView` fills it and hands it to
## `QualityManager.bind_live`; any field may stay null.

var planet_cfg: PlanetTierConfig = null
var view_cfg: EntityViewConfig = null
var renderer: PlanetRenderer = null
var projectiles: ProjectilePools = null
var trails: TrailPool = null
var vfx_pool: VfxPool = null
var sun: DirectionalLight3D = null
