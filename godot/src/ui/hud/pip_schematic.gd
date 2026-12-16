class_name PipSchematic extends Control
## UX-15, 06 s5.6: the 2D picture-in-picture (LOW, web-mobile, battery saver, any tier after a fallback): a cached terrain
## patch about the focus plus an icon dot per visible ship and structure, redrawn at `PipPolicy.schematic_hz`. No second 3D
## render. Ally dots use `UiTokens.RELATION_ALLY`, others `RELATION_ENEMY`, structures draw larger; read through `SimView`.

const DOT_DU: float = 2.0
const STRUCT_DU: float = 3.0

var radius_m: float = 1500.0
var focus: Vector3 = Vector3.RIGHT
var terrain: Terrain = null
var dots: int = 0                         ## dots in the panel at the last refresh

var _xy: PackedVector2Array = PackedVector2Array()
var _col: PackedColorArray = PackedColorArray()
var _big: PackedByteArray = PackedByteArray()
var _tex: ImageTexture = null
var _patch_focus: Vector3 = Vector3.ZERO
var _patch_aspect: float = 1.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true


## Moves the focus; the terrain patch is rebuilt only when it moved by over a quarter of the radius (cached otherwise).
func set_focus(dir: Vector3) -> void:
	focus = dir.normalized()
	var aspect: float = size.x / size.y if size.y > 0.0 else 1.0
	if _tex == null or absf(aspect - _patch_aspect) > 0.01 or focus.angle_to(_patch_focus) * Sphere.PLANET_RADIUS > radius_m * 0.25:
		_patch_focus = focus
		_patch_aspect = aspect
		_tex = ImageTexture.create_from_image(PipMath.patch_image(terrain, focus, radius_m, PipMath.PATCH_N, aspect))
	queue_redraw()


## Re-collects the dots for `team` (the viewer's team) from `v` and redraws.
func refresh(v: SimView, team: int) -> void:
	_xy.clear()
	_col.clear()
	_big.clear()
	if v != null:
		var mask: int = int(HudMath.param("threat_mask")) | int(HudMath.param("tower_mask"))
		var half: Vector2 = size * 0.5
		var p: Vector3 = focus * Sphere.PLANET_RADIUS
		for id: int in v.ids_near(p, radius_m * PipMath.REACH, mask):
			if not v.alive(id) or not v.visible_to(team, id):
				continue
			var off: Vector2 = PipMath.offset(focus, v.pos(id), radius_m, half.y)
			if not PipMath.in_panel(off, half):
				continue
			var _a: bool = _xy.append(off)
			var _b: bool = _col.append(UiTokens.RELATION_ALLY if v.team(id) == team else UiTokens.RELATION_ENEMY)
			var _c: bool = _big.append(1 if v.def_kind(id) != PipMath.KIND_SHIP else 0)
	dots = _xy.size()
	queue_redraw()


func _draw() -> void:
	var rect: Rect2 = Rect2(Vector2.ZERO, size)
	if _tex != null:
		draw_texture_rect(_tex, rect, false)
	else:
		draw_rect(rect, UiTokens.UI_BG_1)
	var c: Vector2 = size * 0.5
	for i: int in _xy.size():
		draw_circle(c + _xy[i], STRUCT_DU if _big[i] != 0 else DOT_DU, _col[i])
	draw_line(c - Vector2(4.0, 0.0), c + Vector2(4.0, 0.0), UiTokens.UI_TEXT_DIM, 1.0)
	draw_line(c - Vector2(0.0, 4.0), c + Vector2(0.0, 4.0), UiTokens.UI_TEXT_DIM, 1.0)
