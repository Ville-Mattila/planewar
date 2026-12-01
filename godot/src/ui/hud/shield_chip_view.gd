class_name ShieldChipView extends Control
## COMPACT Core shield chip (UX-56): ring and "SHIELD m:ss" in the top-centre row, right of the feed ticker. The
## numbers come from the status cluster (StatusMath); REGULAR keeps the badge inside the cluster instead.

var left_s: float = 0.0
var ring01: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_shield(left: float, ring: float) -> void:
	left_s = left
	ring01 = ring
	queue_redraw()


func _draw() -> void:
	var fs: int = HudText.strip_font_size()
	var r: float = HudMath.param("chip_ring_du")
	var c: Vector2 = Vector2(r + 1.0, HudMath.param("chip_h_du") * 0.5)
	HudText.ring(self, c, r, ring01, UiTokens.RELATION_SELF)
	HudText.text(self, Vector2(c.x + r + 4.0, c.y + float(fs) * 0.35),
			tr(&"hud.shield") + " " + Fmt.duration(int(ceilf(left_s))), UiTokens.UI_TEXT, fs)
