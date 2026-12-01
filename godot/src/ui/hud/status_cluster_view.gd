class_name StatusClusterView extends Control
## Consumables (fuel, ammo, bombs, rockets), cooldown rings (flip, boost) and the Core shield timer badge
## (docs/06 s6.4, s7.1; UX-18). Draws a LandingHudData plus the shield numbers; maths in StatusMath.

var data: LandingHudData = LandingHudData.new()
var profile: UiScale.Profile = UiScale.Profile.REGULAR
var shield_left_s: float = 0.0
var shield_ring01: float = 0.0
var shield_shown: bool = false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_data(d: LandingHudData) -> void:
	data = d
	queue_redraw()


## `until_s` = match_rules core_shield_until_s, `clock_s` = SimView.match_clock_s(), `team_flags` = TeamStateView.flags.
func set_shield(team_flags: int, until_s: float, clock_s: float) -> void:
	shield_shown = StatusMath.shield_visible(team_flags, until_s, clock_s)
	shield_left_s = StatusMath.shield_remaining_s(until_s, clock_s)
	shield_ring01 = StatusMath.shield_ring01(until_s, clock_s)
	queue_redraw()


## Consumable rows in draw order: label and value.
func rows() -> Array[PackedStringArray]:
	var out: Array[PackedStringArray] = []
	out.append(PackedStringArray([tr(&"hud.cons.fuel"), "%d%%" % int(roundf(data.fuel01 * 100.0))]))
	out.append(PackedStringArray([tr(&"hud.cons.ammo"), str(data.ammo)]))
	out.append(PackedStringArray([tr(&"hud.cons.bombs"), str(data.bombs)]))
	out.append(PackedStringArray([tr(&"hud.cons.rockets"), str(data.rockets)]))
	return out


## Drawn extent in du, from the control origin: rows and rings start at x 0; the right edge is the boost ring (or the
## shield ring while the badge shows); the top is the first row's cap line, the bottom the ring labels' baseline.
func content_rect() -> Rect2:
	if strip():
		return _strip_rect()
	var fs: float = float(HudText.font_size(profile))
	var r: float = HudMath.param("cooldown_ring_du")
	var top: float = fs * 0.3
	var right: float = r + 2.0 + r * 3.5 + r
	if shield_shown:
		right = r + 2.0 + r * 3.5 + r * 3.5 + fs * 2.0 + HudMath.param("shield_ring_du")
	var bottom: float = float(rows().size() + 1) * fs * 1.3 + 2.0 * r + fs
	return Rect2(0.0, top, right, bottom - top)


## COMPACT form (UX-56): a low strip, two text lines of two columns and the flip / boost rings with their labels beside
## them, at HudText.strip_font_size(). The Core shield badge is not drawn here (ShieldChipView carries it).
func strip() -> bool:
	return profile == UiScale.Profile.COMPACT


func _text_w(s: String, fs: int) -> float:
	return ThemeDB.fallback_font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs).x


## Column widths from worst-case values so the strip does not resize as digits change: [fuel/bombs, ammo/rockets, rings].
func _strip_cols(fs: int) -> PackedFloat32Array:
	var rs: Array[PackedStringArray] = rows()
	var r: float = HudMath.param("strip_ring_du")
	var a: float = maxf(_text_w(rs[0][0] + " 100%", fs), _text_w(rs[2][0] + " 99", fs))
	var b: float = maxf(_text_w(rs[1][0] + " 999", fs), _text_w(rs[3][0] + " 99", fs))
	var c: float = r * 2.0 + 3.0 + maxf(_text_w(tr(&"hud.cd.flip"), fs), _text_w(tr(&"hud.cd.boost"), fs))
	return PackedFloat32Array([a, b, c])


func _strip_rect() -> Rect2:
	var fs: int = HudText.strip_font_size()
	var cols: PackedFloat32Array = _strip_cols(fs)
	var line: float = float(fs) * 1.3
	var r: float = HudMath.param("strip_ring_du")
	var w: float = cols[0] + cols[1] + cols[2] + 2.0 * HudMath.param("strip_gap_du")
	var bottom: float = 2.0 * line - float(fs) * 0.35 + r + 1.0
	return Rect2(0.0, 0.0, w, bottom)


func _draw_strip() -> void:
	var fs: int = HudText.strip_font_size()
	var cols: PackedFloat32Array = _strip_cols(fs)
	var rs: Array[PackedStringArray] = rows()
	var line: float = float(fs) * 1.3
	var gap: float = HudMath.param("strip_gap_du")
	var r: float = HudMath.param("strip_ring_du")
	var xb: float = cols[0] + gap
	var xr: float = xb + cols[1] + gap
	for k: int in 4:                                                  # fuel, ammo / bombs, rockets
		var row: int = k >> 1
		var low: bool = k == 0 and data.fuel01 < HudMath.param("landing_guide_fuel01")
		HudText.text(self, Vector2(xb if k % 2 == 1 else 0.0, float(row + 1) * line),
				rs[k][0] + " " + rs[k][1], UiTokens.UI_WARN if low else UiTokens.UI_TEXT, fs)
	var c1: Vector2 = Vector2(xr + r, line - float(fs) * 0.35)
	var c2: Vector2 = Vector2(xr + r, 2.0 * line - float(fs) * 0.35)
	HudText.ring(self, c1, r, StatusMath.ring_fill(data.flip_cd01),
			UiTokens.UI_OK if StatusMath.ring_ready(data.flip_cd01) else UiTokens.UI_WARN)
	HudText.text(self, c1 + Vector2(r + 3.0, float(fs) * 0.35), tr(&"hud.cd.flip"), UiTokens.UI_TEXT_DIM, fs)
	HudText.ring(self, c2, r, StatusMath.boost_ring_fill(data.boost, data.boost_cd01), _boost_color())
	HudText.text(self, c2 + Vector2(r + 3.0, float(fs) * 0.35), tr(&"hud.cd.boost"), UiTokens.UI_TEXT_DIM, fs)


func _boost_color() -> Color:
	if data.boost == StatusMath.Boost.ACTIVE:
		return UiTokens.UI_ACCENT
	return UiTokens.UI_WARN if data.boost == StatusMath.Boost.COOLING else UiTokens.UI_OK


func _draw() -> void:
	if strip():
		_draw_strip()
		return
	var fs: int = HudText.font_size(profile)
	var r: float = HudMath.param("cooldown_ring_du")
	var rs: Array[PackedStringArray] = rows()
	for i: int in rs.size():
		var low: bool = i == 0 and data.fuel01 < HudMath.param("landing_guide_fuel01")
		HudText.text(self, Vector2(0.0, float(i + 1) * float(fs) * 1.3), rs[i][0] + " " + rs[i][1],
				UiTokens.UI_WARN if low else UiTokens.UI_TEXT, fs)
	var c: Vector2 = Vector2(r + 2.0, float(rs.size() + 1) * float(fs) * 1.3 + r)
	HudText.ring(self, c, r, StatusMath.ring_fill(data.flip_cd01),
			UiTokens.UI_OK if StatusMath.ring_ready(data.flip_cd01) else UiTokens.UI_WARN)
	HudText.text(self, c + Vector2(-r, r + float(fs)), tr(&"hud.cd.flip"), UiTokens.UI_TEXT_DIM, fs)
	var c2: Vector2 = c + Vector2(r * 3.5, 0.0)
	HudText.ring(self, c2, r, StatusMath.boost_ring_fill(data.boost, data.boost_cd01), _boost_color())
	HudText.text(self, c2 + Vector2(-r, r + float(fs)), tr(&"hud.cd.boost"), UiTokens.UI_TEXT_DIM, fs)
	if shield_shown:
		var sr: float = HudMath.param("shield_ring_du")
		var c3: Vector2 = c2 + Vector2(r * 3.5 + float(fs) * 2.0, 0.0)
		HudText.ring(self, c3, sr, shield_ring01, UiTokens.RELATION_SELF)
		HudText.text(self, c3 + Vector2(-r, sr + float(fs)),
				tr(&"hud.shield") + " " + Fmt.duration(int(ceilf(shield_left_s))), UiTokens.UI_TEXT, fs)
