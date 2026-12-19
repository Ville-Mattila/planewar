class_name PipPolicy extends RefCounted
## UX-15, 06 s5.6: how the picture-in-picture is drawn. RENDER_3D = a second SubViewport (HIGH every `every_frames`-th frame,
## MEDIUM at `render_hz`); SCHEMATIC = the 2D fallback (cached terrain patch + icon dots at `schematic_hz`, no second 3D render).
## SCHEMATIC is chosen by: the LOW tier or web-mobile (static), the `pip_2d` setting or battery saver (06 s9.3), the main
## view missing its frame target for `slow_s` (`feed_frame`), or the PiP viewport staying over its draw-call budget for
## `over_budget_frames` frames (`feed_draw_calls`). The two runtime fallbacks latch for the match (never back up, like the
## quality downshift). Numbers: `content/ui/camera.json` `pip`; time-stepped, no Nodes.

enum Mode { RENDER_3D, SCHEMATIC }
enum Why { NONE, TIER, WEB_MOBILE, SETTING, SLOW_MAIN, OVER_BUDGET }

var tier_id: StringName = &"high"
var px: Vector2i = Vector2i(320, 180)
var every_frames: int = 3
var render_hz: float = 0.0
var schematic_hz: float = 4.0
var slow_s: float = 3.0
var miss_factor: float = 1.25
var lod_bias: float = 2.0
var draw_calls_pc: int = 150
var draw_calls_mobile: int = 60
var over_budget_frames: int = 30
var mobile: bool = false                  ## phone build: the 60-call budget applies
var web_mobile: bool = false
var force_2d: bool = false                ## `pip_2d` or battery saver

var _tier_2d: bool = false
var _slow_latched: bool = false
var _over_latched: bool = false
var _slow_t: float = 0.0
var _over_n: int = 0
var _frame: int = 0
var _acc: float = 0.0
var _panel: Dictionary = {}


## Reads `tuning` for the tier `id` ("low" / "medium" / "high"); an unknown id is treated as LOW (the safe 2D side).
func configure(tuning: CameraTuning, id: StringName, p_mobile: bool, p_web_mobile: bool) -> void:
	var s: Dictionary = tuning.section("pip")
	tier_id = id
	mobile = p_mobile or p_web_mobile
	web_mobile = p_web_mobile
	schematic_hz = CameraTuning.as_num(s, "schematic_hz", 4.0)
	slow_s = CameraTuning.as_num(s, "slow_s", 3.0)
	miss_factor = CameraTuning.as_num(s, "miss_factor", 1.25)
	lod_bias = CameraTuning.as_num(s, "lod_bias", 2.0)
	draw_calls_pc = roundi(CameraTuning.as_num(s, "draw_calls_pc", 150.0))
	draw_calls_mobile = roundi(CameraTuning.as_num(s, "draw_calls_mobile", 60.0))
	over_budget_frames = roundi(CameraTuning.as_num(s, "over_budget_frames", 30.0))
	_panel = _dict(s.get("panel_du", {}))
	var t: Dictionary = _dict(_dict(s.get("tiers", {})).get(String(id), {}))
	_tier_2d = str(t.get("mode", "2d")) != "3d"
	var sz: Vector2 = _pair(t.get("px", [320, 180]), Vector2(320.0, 180.0))
	px = Vector2i(roundi(sz.x), roundi(sz.y))
	every_frames = roundi(CameraTuning.as_num(t, "every_frames", 0.0))
	render_hz = CameraTuning.as_num(t, "render_hz", 0.0)


## The draw-call ceiling of the PiP viewport on this device.
func budget() -> int:
	return draw_calls_mobile if mobile else draw_calls_pc


func why() -> Why:
	if _tier_2d:
		return Why.WEB_MOBILE if web_mobile else Why.TIER
	if web_mobile:
		return Why.WEB_MOBILE
	if force_2d:
		return Why.SETTING
	if _slow_latched:
		return Why.SLOW_MAIN
	if _over_latched:
		return Why.OVER_BUDGET
	return Why.NONE


func mode() -> Mode:
	return Mode.SCHEMATIC if why() != Why.NONE else Mode.RENDER_3D


## Main-view frame time `dt` against its tier's `target_fps` (> 0): `slow_s` of consecutive misses latches the fallback.
func feed_frame(dt: float, target_fps: int) -> void:
	if _slow_latched or target_fps <= 0:
		return
	if dt > miss_factor / float(target_fps):
		_slow_t += dt
		_slow_latched = _slow_t >= slow_s
	else:
		_slow_t = 0.0


## Draw calls the PiP viewport submitted this frame: `over_budget_frames` consecutive frames over `budget()` latch the fallback.
func feed_draw_calls(calls: int) -> void:
	if _over_latched:
		return
	if calls > budget():
		_over_n += 1
		_over_latched = _over_n >= over_budget_frames
	else:
		_over_n = 0


## True on the frames the 3D viewport must refresh (HIGH: every `every_frames`-th; MEDIUM: `render_hz`); never in SCHEMATIC.
func render_due(dt: float) -> bool:
	if mode() != Mode.RENDER_3D:
		return false
	if every_frames > 0:
		_frame += 1
		if _frame >= every_frames:
			_frame = 0
			return true
		return false
	return _due(dt, render_hz)


## True at `schematic_hz` in SCHEMATIC mode (the 2D redraw).
func schematic_due(dt: float) -> bool:
	return mode() == Mode.SCHEMATIC and _due(dt, schematic_hz)


func _due(dt: float, hz: float) -> bool:
	if hz <= 0.0:
		return true
	_acc += dt
	if _acc >= 1.0 / hz:
		_acc = fmod(_acc, 1.0 / hz)
		return true
	return false


## Panel size in du for the UI profile (`compact` true under 500 du of height).
func panel_du(compact: bool) -> Vector2:
	return _pair(_panel.get("compact" if compact else "regular", null), Vector2(320.0, 180.0))


static func _dict(v: Variant) -> Dictionary:
	if v is Dictionary:
		var d: Dictionary = v
		return d
	return {}


static func _pair(v: Variant, fallback: Vector2) -> Vector2:
	if v is Array:
		var a: Array = v
		if a.size() == 2:
			return Vector2(_num(a[0]), _num(a[1]))
	return fallback


static func _num(v: Variant) -> float:
	return CameraTuning.as_num({"v": v}, "v", 0.0)
