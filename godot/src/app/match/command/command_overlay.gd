class_name CommandOverlay extends Control
## APP-05: the screen-space drawing of command play: markers on selected units, their order and rally lines, the box and
## paint selection, the placement ghost with its footprint tint, the build rings, ping marks and the pad reticle. Draws
## only while there is something to show (no cost while nothing is selected or armed).

const LIFT_M: float = 2.0            ## ground drawing floats this high above the terrain
const RING_SEGMENTS: int = 64
const LINE_SEGMENTS: int = 16
const MARK_MIN_DU: float = 12.0
const PING_S: float = 3.0
const RETICLE_DU: float = 10.0

var picker: CommandPicker = null
var selection: SelectionSet = null
var build: CommandBuild = null
var orders: CommandOrders = null
var box: Rect2 = Rect2()
var box_on: bool = false
var paint_center: Vector2 = Vector2.ZERO
var paint_radius: float = 0.0          ## 0 = no paint circle
var reticle: bool = false

var _pings: Array[Vector4] = []        ## xyz world point, w seconds left
var _footprint: BuildFootprint = BuildFootprint.new(Sphere.GRID_BUILD)


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


func ping(at: Vector3) -> void:
	_pings.append(Vector4(at.x, at.y, at.z, PING_S))


func ping_count() -> int:
	return _pings.size()


## Anything to draw this frame.
func busy() -> bool:
	return box_on or paint_radius > 0.0 or reticle or not _pings.is_empty() \
			or (selection != null and selection.size() > 0) or (build != null and build.is_placing())


func _process(delta: float) -> void:
	for i: int in range(_pings.size() - 1, -1, -1):
		_pings[i].w -= delta
		if _pings[i].w <= 0.0:
			_pings.remove_at(i)
	var want: bool = busy()
	if visible != want:
		visible = want
	if want:
		queue_redraw()


func _draw() -> void:
	if picker == null or picker.controller == null or not picker.controller.is_running() or picker.camera == null:
		return
	if build != null and build.is_placing():
		_draw_rings()
		_draw_ghost()
	if selection != null:
		for id: int in selection.ids():
			_draw_marker(id)
	if box_on:
		draw_rect(box, Color(UiTokens.UI_ACCENT, 0.15))
		draw_rect(box, UiTokens.UI_ACCENT, false, 1.5)
	if paint_radius > 0.0:
		draw_arc(paint_center, paint_radius, 0.0, TAU, RING_SEGMENTS, UiTokens.UI_ACCENT, 2.0)
	for p: Vector4 in _pings:
		var w: Vector3 = Vector3(p.x, p.y, p.z)
		if picker.on_screen(w):
			draw_arc(picker.screen_of(w), MARK_MIN_DU * (2.0 - p.w / PING_S), 0.0, TAU, 24, UiTokens.UI_WARN, 3.0)
	if reticle:
		var c: Vector2 = size * 0.5
		draw_arc(c, RETICLE_DU, 0.0, TAU, 24, UiTokens.UI_TEXT, 1.5)
		draw_circle(c, 1.5, UiTokens.UI_TEXT)


func _draw_marker(id: int) -> void:
	var v: SimView = picker.controller.view()
	if not v.alive(id):
		return
	var p: Vector3 = picker.anchor(id)
	if picker.on_screen(p):
		var at: Vector2 = picker.screen_of(p)
		var r: float = maxf(MARK_MIN_DU, picker.screen_radius(p, v.radius(id)))
		draw_arc(at, r, 0.0, TAU, 32, UiTokens.RELATION_SELF, 2.0)
		draw_rect(Rect2(at + Vector2(-r, r + 3.0), Vector2(2.0 * r * v.hp01(id), 3.0)), UiTokens.UI_OK)
	if orders != null and orders.rally.has(id):
		_draw_path(v.pos(id), orders.rally[id], UiTokens.UI_ACCENT)
		_draw_flag(orders.rally[id])
	var o: OrderSpec = v.order_head(id)
	if o == null:
		return
	var to: Vector3 = o.point
	if o.target != 0 and v.alive(o.target):
		to = v.pos(o.target)
	if to != Vector3.ZERO:
		var col: Color = UiTokens.UI_DANGER if o.kind == OrderSpec.Kind.ATTACK else UiTokens.UI_OK
		_draw_path(v.pos(id), to, col)
		_draw_flag(to)


## A line along the ground between the two points, broken where it leaves the screen.
func _draw_path(from: Vector3, to: Vector3, col: Color) -> void:
	var a: Vector3 = from.normalized()
	var b: Vector3 = to.normalized()
	if a.angle_to(b) < 0.0001:
		return
	var prev: Vector3 = from
	for i: int in range(1, LINE_SEGMENTS + 1):
		var next: Vector3 = picker.on_terrain(a.slerp(b, float(i) / LINE_SEGMENTS), LIFT_M)
		if picker.on_screen(prev) and picker.on_screen(next):
			draw_line(picker.screen_of(prev), picker.screen_of(next), col, 1.5)
		prev = next


func _draw_flag(at: Vector3) -> void:
	var p: Vector3 = picker.on_terrain(at, LIFT_M)
	if picker.on_screen(p):
		var s: Vector2 = picker.screen_of(p)
		draw_line(s, s + Vector2(0.0, -16.0), UiTokens.UI_TEXT, 2.0)
		draw_colored_polygon(PackedVector2Array([s + Vector2(0.0, -16.0), s + Vector2(12.0, -12.0), s + Vector2(0.0, -8.0)]), UiTokens.UI_ACCENT)


## The footprint cells of the ghost, tinted by validity, plus the pending outline and the reason line.
func _draw_ghost() -> void:
	var m: PlacementMachine = build.placement.machine
	if m.cell < 0 or (m.state != PlacementMachine.State.POSITIONING and m.state != PlacementMachine.State.SENT):
		return
	var sd: StructureDef = ContentDB.structure(ContentDB.def_index(m.def_id))
	if sd == null or sd.footprint.size() != 2:
		return
	var tint: Color = UiTokens.UI_ACCENT if build.placement.show_pending() else PlacementRules.tint(build.placement.reject)
	for cell: int in _footprint.cells(m.cell, sd.footprint[0], sd.footprint[1], m.rotation):
		var corners: PackedVector2Array = PackedVector2Array()
		for d: Vector3 in Sphere.cell_bounds_dirs(cell, Sphere.GRID_BUILD):
			var p: Vector3 = picker.on_terrain(d, LIFT_M)
			if not picker.on_screen(p):
				break
			var _a: bool = corners.append(picker.screen_of(p))
		if corners.size() == 4 and not Geometry2D.triangulate_polygon(corners).is_empty():
			draw_colored_polygon(corners, Color(tint, 0.45))
			var _b: bool = corners.append(corners[0])
			draw_polyline(corners, tint, 1.0)
	var centre: Vector3 = picker.on_terrain(Sphere.cell_center_dir(m.cell, Sphere.GRID_BUILD), sd.height_m)
	if not picker.on_screen(centre):
		return
	var text: String = tr(&"ui.cmd.place.pending")
	if not build.placement.show_pending():
		text = tr(&"ui.cmd.place.ok") if build.placement.is_valid() else build.reason_line()
	draw_string(ThemeDB.fallback_font, picker.screen_of(centre) + Vector2(-120.0, -12.0), text,
			HORIZONTAL_ALIGNMENT_CENTER, 240.0, 14, tint)


func _draw_rings() -> void:
	var m: PlacementMachine = build.placement.machine
	for ring: PlacementRing in PlacementRings.rings(picker.controller.view(), picker.team(), m.def_id):
		var center: Vector3 = ring.center
		if ring.follows_ghost:
			if m.cell < 0:
				continue
			center = Sphere.cell_center_dir(m.cell, Sphere.GRID_BUILD)
		var n: Vector3 = center.normalized()
		var t: Vector3 = Sphere.tangent_frame(n).x
		var angle: float = ring.radius_m / Sphere.PLANET_RADIUS
		var prev: Vector3 = Vector3.ZERO
		for i: int in RING_SEGMENTS + 1:
			var side: Vector3 = t.rotated(n, TAU * float(i) / RING_SEGMENTS)
			var p: Vector3 = picker.on_terrain(n * cos(angle) + side * sin(angle), LIFT_M)
			if i > 0 and picker.on_screen(prev) and picker.on_screen(p):
				draw_line(picker.screen_of(prev), picker.screen_of(p), ring.color(), 1.5)
			prev = p
