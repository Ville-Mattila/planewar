class_name LandingGuideView extends Control
## Landing guide (docs/06 s6.4): vertical speed, horizontal speed and "nose from vertical" gauges (green safe, amber
## damage, red destruction), the flare cue, and in the hover phase the pad ring with a drift arrow. All numbers in
## LandingMath / hud.json; this script only draws a LandingHudData.

const GAUGE_UNIT: Dictionary = {"vert": "mps", "horiz": "mps", "nose": "deg"}

var data: LandingHudData = LandingHudData.new()
var profile: UiScale.Profile = UiScale.Profile.REGULAR


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_data(d: LandingHudData) -> void:
	data = d
	visible = d.visible and not d.docked
	queue_redraw()


func _draw() -> void:
	if not data.visible or data.docked:
		return
	var compact: bool = profile == UiScale.Profile.COMPACT
	var fs: int = GuideLayout.fs() if compact else HudText.font_size(profile)   # COMPACT: the 12 du floor, as the status strip
	var w: float = HudMath.param("gauge_width_du")
	var step: float = HudMath.param("guide_compact_step_du") if compact else float(fs) * 2.4
	_gauge(0, &"hud.land.vert", data.v_vert, "vert", LandingMath.zone_vert(data.v_vert), fs, step)
	_gauge(1, &"hud.land.horiz", data.v_horiz, "horiz", LandingMath.zone_horiz(data.v_horiz), fs, step)
	_gauge(2, &"hud.land.nose", data.nose_deg, "nose", LandingMath.zone_nose(data.nose_deg), fs, step)
	var cue: String = _cue()
	if cue.is_empty():
		return
	var col: Color = UiTokens.UI_TEXT_DIM if data.pad_occupied else UiTokens.UI_ACCENT
	if compact:                      # cue and pad ring sit right of the widest label, inside the guide row (UX-57)
		var labels: PackedStringArray = worst_labels()
		var rr: Rect2 = GuideLayout.ring_rect(labels)
		draw_multiline_string(ThemeDB.fallback_font, Vector2(rr.position.x, ThemeDB.fallback_font.get_ascent(fs)), cue,
				HORIZONTAL_ALIGNMENT_LEFT, GuideLayout.right_w(labels), fs, -1, col)
		if _ring_shown():
			_draw_pad_ring(rr.get_center(), HudMath.param("guide_compact_ring_du"))
		return
	var y: float = 3.0 * step + float(fs)
	HudText.text(self, Vector2(0.0, y), cue, col, fs)
	if _ring_shown():
		_draw_pad_ring(Vector2(w + HudMath.param("guide_regular_ring_dx_du"), step), HudMath.param("drift_arrow_du"))


## The cue string of the current phase ("" = none).
func _cue() -> String:
	if data.pad_occupied:
		return tr(&"hud.land.occupied")
	if data.phase == LandingMath.Phase.FLARE:
		return tr(&"hud.land.flare")
	return tr(&"hud.land.hover") if data.phase == LandingMath.Phase.HOVER else ""


func _ring_shown() -> bool:
	return not data.pad_occupied and data.phase == LandingMath.Phase.HOVER


## Gauge labels with their widest value (3 digits for the nose angle, 2 for the speeds) in the current locale.
func worst_labels() -> PackedStringArray:
	return PackedStringArray([tr(&"hud.land.vert") + " 99", tr(&"hud.land.horiz") + " 99", tr(&"hud.land.nose") + " 180"])


func all_cues() -> PackedStringArray:
	return PackedStringArray([tr(&"hud.land.flare"), tr(&"hud.land.hover"), tr(&"hud.land.occupied")])


## Drawn extent in du from the control origin, measured with the shipped font (UX-57): COMPACT = the union of the label,
## bar, cue and ring rects of GuideLayout for every phase; REGULAR = rows at 2.4 x text size, cue below.
func content_rect() -> Rect2:
	if profile == UiScale.Profile.COMPACT:
		return GuideLayout.extent(worst_labels(), all_cues())
	var fs: float = float(HudText.font_size(profile))
	return Rect2(0.0, 0.0, HudMath.param("gauge_width_du") + HudMath.param("guide_regular_ring_dx_du") + HudMath.param("drift_arrow_du"), 3.0 * fs * 2.4 + fs)


func _gauge(row: int, key: StringName, value: float, kind: String, z: LandingMath.Zone, fs: int, step: float) -> void:
	var safe: float = HudMath.param("gauge_%s_safe_%s" % [kind, GAUGE_UNIT[kind]])
	var damage: float = HudMath.param("gauge_%s_damage_%s" % [kind, GAUGE_UNIT[kind]])
	var at: Vector2 = Vector2(0.0, float(row) * step)
	var base: float = GuideLayout.baseline(row) - at.y if profile == UiScale.Profile.COMPACT else float(fs)
	var col: Color = LandingMath.zone_color(z)
	var compact: bool = profile == UiScale.Profile.COMPACT
	var bar_y: float = GuideLayout.bar_rect(row).position.y - at.y if compact else float(fs) + HudMath.param("guide_bar_dy_du")
	var bar_h: float = HudMath.param("guide_compact_bar_h_du") if compact else HudMath.param("gauge_height_du")
	HudText.text(self, at + Vector2(0.0, base), tr(key) + " " + str(int(roundf(value))), col, fs)
	HudText.bar(self, Rect2(at + Vector2(0.0, bar_y), Vector2(HudMath.param("gauge_width_du"), bar_h)),
			LandingMath.fill01(value, damage), col, LandingMath.safe_tick01(safe, damage))


func _draw_pad_ring(c: Vector2, r: float) -> void:
	var col: Color = UiTokens.UI_TEXT_DIM if data.pad_occupied else UiTokens.UI_OK
	draw_arc(c, r, 0.0, TAU, 32, col, HudMath.param("line_du"))
	if data.drift != Vector2.ZERO:
		var d: Vector2 = data.drift * (r / HudMath.param("drift_arrow_du"))
		draw_line(c, c + d, UiTokens.UI_WARN, HudMath.param("line_du") + 1.0)
		draw_circle(c + d, 2.0, UiTokens.UI_WARN)
