class_name QualityApplier extends RefCounted
## TA-31: applies the engine-level rows of the 03 s13 table: `scaling_3d/scale`, MSAA, sun shadows, mesh LOD
## `threshold_pixels`, `Engine.max_fps` (and vsync when uncapped). The per-match rows (planet K / depth, chunk
## builds, caps, pools, particles, trails) go through `QualityLive`. The physics tick never changes (it is the sim
## protocol constant), so nothing here touches `physics_ticks_per_second`. Every number is read from the tier def.

const MOBILE_FPS: int = 30     ## 06 s9.3 / 01 s8.2: Android caps at 30 (60 optional on HIGH, a settings choice)



## Applies `tier` to `viewport` and `sun` (either may be null) and the engine frame cap. Returns the 3D scale used.
static func apply_engine(tier: QualityTierDef, probe: QualityProbe, viewport: Viewport, sun: DirectionalLight3D, tiers: Array[QualityTierDef] = []) -> float:
	var raw: Dictionary = tier.raw
	var scale: float = Def.num(raw.get("scaling_3d_scale", 1.0))
	if viewport != null:
		if probe.is_deck and viewport.get_visible_rect().size.y <= Def.num(raw.get("deck_native_height_px", 0)):
			scale = maxf(scale, Def.num(raw.get("scaling_3d_scale_deck", scale)))   # 03 s13: MEDIUM on Deck renders 1.0 at its native 800p
		viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		viewport.scaling_3d_scale = scale
		viewport.msaa_3d = msaa_of(roundi(Def.num(raw.get("msaa_samples", 0))))
		viewport.mesh_lod_threshold = lod_threshold(raw, probe, tiers)
	apply_shadows(raw.get("sun_shadows", {}), sun)
	Engine.max_fps = max_fps_for(tier, probe)
	if Engine.max_fps == 0:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	return scale


static func msaa_of(samples: int) -> Viewport.MSAA:
	if samples >= 4:
		return Viewport.MSAA_4X
	if samples >= 2:
		return Viewport.MSAA_2X
	return Viewport.MSAA_DISABLED


## 07 s4.6 `threshold_pixels` is per platform, not per tier (03 s13, R0 C2-29): the HIGH row's value (1.0) on PC and
## Deck, the LOW row's value (3.0) on mobile and web builds. With no `tiers` list the tier's own value is used.
static func lod_threshold(raw: Dictionary, probe: QualityProbe, tiers: Array[QualityTierDef] = []) -> float:
	if tiers.size() >= 2:
		var row: Dictionary = tiers[0].raw if (probe.is_phone() or probe.is_web) else tiers[tiers.size() - 1].raw
		return Def.num(row.get("lod_threshold_pixels", 1.0))
	if probe.is_deck and raw.has("lod_threshold_pixels_deck"):
		return Def.num(raw.get("lod_threshold_pixels_deck", 1.0))
	return Def.num(raw.get("lod_threshold_pixels", 1.0))


## `Engine.max_fps`: the tier's cap, but a phone never exceeds MOBILE_FPS (06 s9.3, 01 s8.2: 30 fps stable on mobile).
static func max_fps_for(tier: QualityTierDef, probe: QualityProbe) -> int:
	var cap: int = roundi(Def.num(tier.raw.get("max_fps", 0)))
	if probe.is_phone():
		return MOBILE_FPS if cap == 0 else mini(cap, MOBILE_FPS)
	return cap


## The frame rate the downshift measures against: the tier target, capped at MOBILE_FPS on a phone.
static func target_fps_for(tier: QualityTierDef, probe: QualityProbe) -> int:
	var t: int = roundi(Def.num(tier.raw.get("target_fps", 60)))
	return mini(t, MOBILE_FPS) if probe.is_phone() else t


## `shadows` is the tier's `sun_shadows` block: off, or map size / splits / max distance (HIGH, PC only).
static func apply_shadows(shadows: Variant, sun: DirectionalLight3D) -> void:
	var d: Dictionary = shadows if shadows is Dictionary else {}
	var on: bool = Def.flag(d.get("enabled", false))
	if sun == null:
		return
	sun.shadow_enabled = on
	if not on:
		return
	var splits: int = roundi(Def.num(d.get("splits", 2)))
	if splits >= 4:
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	elif splits >= 2:
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	else:
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = Def.num(d.get("max_distance_m", sun.directional_shadow_max_distance))
	RenderingServer.directional_shadow_atlas_set_size(roundi(Def.num(d.get("map_size", 2048))), true)
