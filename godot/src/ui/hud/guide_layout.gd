class_name GuideLayout extends RefCounted
## Pure COMPACT layout of the Landing guide (06 s4.3, s6.4; UX-57). Three gauge rows (label + bar) on the left; the cue
## text (wrapped) and the pad ring in the column right of the widest label. Every rect is measured with the shipped font at
## the strip text size so a longer locale string moves the column instead of colliding. Numbers from content/ui/hud.json.


static func fs() -> int:
	return HudText.strip_font_size()


static func _font() -> Font:
	return ThemeDB.fallback_font


## Width of `s` at the strip text size.
static func text_w(s: String) -> float:
	return _font().get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1.0, fs()).x


## Baseline of gauge row `i`: the font's ascent below the row top, so accents stay inside the guide row.
static func baseline(i: int) -> float:
	return float(i) * HudMath.param("guide_compact_step_du") + _font().get_ascent(fs())


## Gauge label rect of row `i`: the full glyph box, row top to baseline plus the font's descent.
static func label_rect(i: int, text: String) -> Rect2:
	return Rect2(0.0, float(i) * HudMath.param("guide_compact_step_du"), text_w(text), _font().get_ascent(fs()) + _font().get_descent(fs()))


static func bar_rect(i: int) -> Rect2:
	var y: float = baseline(i) + _font().get_descent(fs()) + HudMath.param("guide_compact_bar_dy_du")   # dy = gap below the label's descent
	return Rect2(0.0, y, HudMath.param("gauge_width_du"), HudMath.param("guide_compact_bar_h_du"))


## Left column width: the bars' width, or the widest label when that is longer.
static func col_w(labels: PackedStringArray) -> float:
	var w: float = HudMath.param("gauge_width_du")
	for s: String in labels:
		w = maxf(w, text_w(s))
	return w


static func right_x(labels: PackedStringArray) -> float:
	return col_w(labels) + HudMath.param("guide_col_gap_du")


static func right_w(labels: PackedStringArray) -> float:
	return HudMath.param("landing_guide_w_du") - right_x(labels)


## The wrapped cue's drawn rect (top-left at the column's top).
static func cue_rect(cue: String, labels: PackedStringArray) -> Rect2:
	var sz: Vector2 = _font().get_multiline_string_size(cue, HORIZONTAL_ALIGNMENT_LEFT, right_w(labels), fs())
	return Rect2(right_x(labels), 0.0, sz.x, sz.y)


static func ring_rect(labels: PackedStringArray) -> Rect2:
	var r: float = HudMath.param("guide_compact_ring_du")
	return Rect2(right_x(labels), HudMath.param("landing_guide_h_du") - 2.0 * r, 2.0 * r, 2.0 * r)


## Every drawn rect for the current strings: labels, bars, the three cues and the ring (the phase-independent extent).
static func all_rects(labels: PackedStringArray, cues: PackedStringArray) -> Array[Rect2]:
	var out: Array[Rect2] = []
	for i: int in labels.size():
		out.append(label_rect(i, labels[i]))
		out.append(bar_rect(i))
	for c: String in cues:
		out.append(cue_rect(c, labels))
	out.append(ring_rect(labels))
	return out


static func extent(labels: PackedStringArray, cues: PackedStringArray) -> Rect2:
	var u: Rect2 = Rect2(0.0, 0.0, 0.0, 0.0)
	for r: Rect2 in all_rects(labels, cues):
		u = u.merge(r)
	return u


## True when `a` and `b` are at least the hud.json `guide_min_gap_du` apart.
static func clear(a: Rect2, b: Rect2) -> bool:
	return not a.grow(HudMath.param("guide_min_gap_du") - 0.01).intersects(b)
