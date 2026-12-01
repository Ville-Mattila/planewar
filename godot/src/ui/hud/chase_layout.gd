class_name ChaseLayout extends RefCounted
## Pure anchors of the Chase HUD widgets (06 s4.3 layout table; UX-51, UX-56). Numbers from content/ui/hud.json.
## The status cluster takes the "Consumables" row (bottom-centre, 8 du above the bottom edge). When that would overlap
## the Landing guide row (centre, +landing_guide_dy_du), the cluster lifts so its bottom edge sits chase_gap_du above the
## guide; if it then covers the screen centre it moves right of the reticle centre by reticle_clear_du. The barrel
## readout has no row of its own and sits centred directly above the drawn cluster.


## Top-left of a bottom-centre block of `size` du whose bottom edge is `lift` du above the margin.
static func bottom_centre(canvas_du: Vector2, size: Vector2, lift: float = 0.0) -> Vector2:
	return Vector2((canvas_du.x - size.x) * 0.5, canvas_du.y - HudMath.param("chase_margin_du") - lift - size.y)


## The Landing guide row in canvas du (centre-anchored, offset down by landing_guide_dy_du).
static func guide_rect(canvas_du: Vector2) -> Rect2:
	var s: Vector2 = Vector2(HudMath.param("landing_guide_w_du"), HudMath.param("landing_guide_h_du"))
	return Rect2(Vector2(canvas_du.x * 0.5 - s.x * 0.5, canvas_du.y * 0.5 + HudMath.param("landing_guide_dy_du") - s.y * 0.5), s)


## Where the DRAWN status content (size `content_size`) sits in the canvas: top-left in du.
static func drawn_pos(canvas_du: Vector2, content_size: Vector2) -> Vector2:
	var p: Vector2 = bottom_centre(canvas_du, content_size)
	var g: Rect2 = guide_rect(canvas_du)
	if not Rect2(p, content_size).intersects(g):
		return p
	p.y = g.position.y - HudMath.param("chase_gap_du") - content_size.y
	if p.y < canvas_du.y * 0.5 and p.y + content_size.y > canvas_du.y * 0.5:
		p.x = canvas_du.x * 0.5 + HudMath.param("reticle_clear_du")
	return p


## Top-left of the status cluster control so the DRAWN content (`content`, from StatusClusterView.content_rect) lands at drawn_pos.
static func status_pos(canvas_du: Vector2, content: Rect2) -> Vector2:
	var p: Vector2 = drawn_pos(canvas_du, content.size)
	return Vector2(p.x - content.position.x, p.y - content.position.y)


## Barrel readout centred above the drawn status content, `chase_gap_du` clear of its top.
static func barrel_pos(canvas_du: Vector2, content: Rect2, barrel_size: Vector2) -> Vector2:
	var p: Vector2 = drawn_pos(canvas_du, content.size)
	return Vector2(p.x + (content.size.x - barrel_size.x) * 0.5, p.y - HudMath.param("chase_gap_du") - barrel_size.y)
