class_name QualityApplier extends RefCounted
## TA-31: applies the engine-level rows of the 03 s13 table: `scaling_3d/scale`, MSAA, sun shadows, mesh LOD
## `threshold_pixels`, `Engine.max_fps` (and vsync when uncapped). The per-match rows (planet K / depth, chunk
## builds, caps, pools, particles, trails) go through `QualityLive`. The physics tick never changes (it is the sim
## protocol constant), so nothing here touches `physics_ticks_per_second`. Every number is read from the tier def.

const DECK_NATIVE_HEIGHT_PX: int = 800     ## 03 s13: MEDIUM on Deck renders 1.0 at its native 800p
const DECK_SCALE: float = 1.0


## Applies `tier` to `viewport` and `sun` (either may be null) and the engine frame cap. Returns the 3D scale used.
static func apply_engine(tier: QualityTierDef, probe: QualityProbe, viewport: Viewport, sun: DirectionalLight3D) -> float:
	var raw: Dictionary = tier.raw
	var scale: float = Def.num(raw.get("scaling_3d_scale", 1.0))
	if viewport != null:
		if probe.is_deck and viewport.get_visible_rect().size.y <= float(DECK_NATIVE_HEIGHT_PX):
			scale = maxf(scale, DECK_SCALE)
		viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		viewport.scaling_3d_scale = scale
		viewport.msaa_3d = msaa_of(roundi(Def.num(raw.get("msaa_samples", 0))))
		viewport.mesh_lod_threshold = lod_threshold(raw, probe)
	apply_shadows(raw.get("sun_shadows", {}), sun)
	Engine.max_fps = roundi(Def.num(raw.get("max_fps", 0)))
	if Engine.max_fps == 0:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	return scale


static func msaa_of(samples: int) -> Viewport.MSAA:
	if samples >= 4:
		return Viewport.MSAA_4X
	if samples >= 2:
		return Viewport.MSAA_2X
	return Viewport.MSAA_DISABLED


## 07 s4.6 `threshold_pixels`: per platform, so MEDIUM carries a `_deck` value used on the Deck.
static func lod_threshold(raw: Dictionary, probe: QualityProbe) -> float:
	if probe.is_deck and raw.has("lod_threshold_pixels_deck"):
		return Def.num(raw.get("lod_threshold_pixels_deck", 1.0))
	return Def.num(raw.get("lod_threshold_pixels", 1.0))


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
