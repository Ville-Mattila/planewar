class_name ChaseLayout extends RefCounted
## Pure anchors of the Chase HUD widgets (06 s4.3 layout table; UX-51, UX-56). Numbers from content/ui/hud.json.
## The status cluster takes the "Consumables" row (bottom-centre, 8 du above the bottom edge) in both forms; the barrel
## readout has no row of its own and sits centred directly above the drawn cluster. In COMPACT the Core shield badge is a
## chip right of the feed ticker (the strip has no room for it).


## Top-left of a bottom-centre block of `size` du whose bottom edge is `lift` du above the margin.
static func bottom_centre(canvas_du: Vector2, size: Vector2, lift: float = 0.0) -> Vector2:
	return Vector2((canvas_du.x - size.x) * 0.5, canvas_du.y - HudMath.param("chase_margin_du") - lift - size.y)


## The Landing guide row in canvas du (offset down by landing_guide_dy_du). COMPACT keeps the 06 s4.3 centre anchor;
## REGULAR (UX-68) moves it left of the centre keep-out so the gauge bars clear the pitch ladder and the ship silhouette.
static func guide_rect(canvas_du: Vector2, profile: UiScale.Profile = UiScale.Profile.COMPACT) -> Rect2:
	var s: Vector2 = Vector2(HudMath.param("landing_guide_w_du"), HudMath.param("landing_guide_h_du"))
	var x: float = canvas_du.x * 0.5 - s.x * 0.5
	if profile != UiScale.Profile.COMPACT:
		x = canvas_du.x * 0.5 - HudMath.param("landing_guide_keepout_half_w_du") - HudMath.param("chase_gap_du") - s.x
	return Rect2(Vector2(x, canvas_du.y * 0.5 + HudMath.param("landing_guide_dy_du") - s.y * 0.5), s)


## The pitch ladder's drawn extent (bars, labels, full half range) around the canvas centre; FlightInstruments draws it.
static func ladder_rect(canvas_du: Vector2) -> Rect2:
	var hw: float = HudMath.param("ladder_width_du") * 0.5 + 4.0 + HudMath.param("ladder_label_w_du")
	var hh: float = HudMath.param("ladder_half_range_deg") * HudMath.param("ladder_px_per_deg") + HudMath.param("font_du")
	return Rect2(canvas_du * 0.5 - Vector2(hw, hh), Vector2(hw, hh) * 2.0)


## The centre keep-out the REGULAR guide stays left of: the ladder and the chase-view ship silhouette.
static func keepout_rect(canvas_du: Vector2) -> Rect2:
	var l: Rect2 = ladder_rect(canvas_du)
	var hw: float = maxf(HudMath.param("landing_guide_keepout_half_w_du"), l.size.x * 0.5)
	return Rect2(Vector2(canvas_du.x * 0.5 - hw, l.position.y), Vector2(hw * 2.0, l.size.y))


## Top-left of the status cluster control so the DRAWN content (`content`, from StatusClusterView.content_rect) is centred.
static func status_pos(canvas_du: Vector2, content: Rect2) -> Vector2:
	var p: Vector2 = bottom_centre(canvas_du, content.size)
	return Vector2(p.x - content.position.x, p.y - content.position.y)


## Barrel readout centred above the drawn status content, `chase_gap_du` clear of its top.
static func barrel_pos(canvas_du: Vector2, content: Rect2, barrel_size: Vector2) -> Vector2:
	return bottom_centre(canvas_du, barrel_size, content.size.y + HudMath.param("chase_gap_du"))


## COMPACT Core shield chip: on the feed ticker's row (top-centre, y feed_y_du), `chase_gap_du` right of the ticker.
static func chip_rect(canvas_du: Vector2) -> Rect2:
	var x: float = (canvas_du.x + HudMath.param("feed_w_du")) * 0.5 + HudMath.param("chase_gap_du")
	return Rect2(Vector2(x, HudMath.param("feed_y_du")), Vector2(HudMath.param("chip_w_du"), HudMath.param("chip_h_du")))
