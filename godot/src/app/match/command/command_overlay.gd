class_name CommandOverlay extends Control
## APP-05: the screen-space drawing of command play: markers on selected units, their order and rally lines, the box and
## paint selection, the placement ghost with its footprint tint, the build rings, ping marks and the pad reticle. Draws
## only while there is something to show (no cost while nothing is selected or armed).

const LIFT_M: float = 2.0            ## ground drawing floats this high above the terrain
const RING_SEGMENTS: int = 64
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
var marks: bool = true                 ## false while flying: no marker or order line over the flown ship
var markers: CommandMarkers = CommandMarkers.new()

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
			or _marking() or (build != null and build.is_placing())


func _marking() -> bool:
	return marks and selection != null and selection.size() > 0


func _process(delta: float) -> void:
	for i: int in range(_pings.size() - 1, -1, -1):
		_pings[i].w -= delta
		if _pings[i].w <= 0.0:
			_pings.remove_at(i)
	var want: bool = busy()
	if want and _marking() and picker != null and picker.camera != null and picker.controller.is_running():
		markers.update(picker, selection.ids(), orders, delta)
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
	if _marking():
		markers.draw(self, picker)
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
