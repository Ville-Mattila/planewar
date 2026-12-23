class_name EarthClock
extends RefCounted
## Earth Clock (08 I-24, FEAT-32): the Earth in the sky waxes from a crescent at 0:00 to full at Core Exposure (the
## mode's `core_exposure_s`; 20:00 in 1v1, 30:00 in long-form modes) and the night earthshine rises from 60 % to 100 %
## over the same span, so the clock reads without the HUD. All static; the two global shader uniforms below are read
## by `planet/shaders/sky_moon.gdshader` (`earth_lit`) and `shaders/moon_light.gdshaderinc` (`earth_shine`).
## Both default to 1.0 (full Earth, full earthshine): modes without a `core_exposure_s` (missions) never call `apply`.
## The three tuning numbers are art, not sim state (no replay or hash effect), so they stay here as constants.

const LIT_PARAM: StringName = &"earth_lit"        ## lit fraction of the disc, 0..1 (1 = full Earth)
const SHINE_PARAM: StringName = &"earth_shine"    ## earthshine multiplier, 0..1
const CRESCENT_LIT: float = 0.12                  ## lit fraction at 0:00 (a thin crescent)
const SHINE_START: float = 0.60                   ## 08 I-24: earthshine 60 % at 0:00
const SHINE_END: float = 1.00                     ## 100 % at Core Exposure

static var _registered: bool = false
static var _progress: float = 1.0   ## last progress pushed by `apply_progress` (1 = full); tests read it, headless cannot read globals


## Registers both globals once (default full). Called by `MoonLight.ensure_globals`, before any sky or lit material.
static func ensure_globals() -> void:
	if _registered:
		return
	_registered = true
	if ProjectSettings.has_setting("shader_globals/" + String(LIT_PARAM)):
		return   # declared in project.godot (the ci lane's [shader_globals]); nothing to add
	RenderingServer.global_shader_parameter_add(LIT_PARAM, RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 1.0)
	RenderingServer.global_shader_parameter_add(SHINE_PARAM, RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 1.0)


## 0..1 position on the ramp: 0 at the match start, 1 at `exposure_s` and after. No clock (exposure <= 0) = 1.
static func progress(elapsed_s: float, exposure_s: float) -> float:
	if exposure_s <= 0.0:
		return 1.0
	return clampf(elapsed_s / exposure_s, 0.0, 1.0)


static func lit_fraction(p: float) -> float:
	return lerpf(CRESCENT_LIT, 1.0, clampf(p, 0.0, 1.0))


static func shine(p: float) -> float:
	return lerpf(SHINE_START, SHINE_END, clampf(p, 0.0, 1.0))


## The progress last pushed (1.0 before any `apply` and after `reset`).
static func current_progress() -> float:
	return _progress


## Pushes the ramp at progress `p` to the shaders.
static func apply_progress(p: float) -> void:
	ensure_globals()
	_progress = clampf(p, 0.0, 1.0)
	RenderingServer.global_shader_parameter_set(LIT_PARAM, lit_fraction(p))
	RenderingServer.global_shader_parameter_set(SHINE_PARAM, shine(p))


## Pushes the ramp for a match `elapsed_s` into a mode with `exposure_s` (`MatchRules.core_exposure_s`).
static func apply(elapsed_s: float, exposure_s: float) -> void:
	apply_progress(progress(elapsed_s, exposure_s))


## Back to full Earth and full earthshine (menus, missions, after a match).
static func reset() -> void:
	apply_progress(1.0)
