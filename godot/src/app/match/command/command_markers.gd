class_name CommandMarkers extends RefCounted
## APP-05: rings, HP bars and order / rally lines of the selection, within the UI frame budget at 200 units: the markers
## are two multimeshes refreshed `SLICE` a frame in turns; the lines' terrain points are kept and rebuilt at 10 Hz; past
## `LINE_CAP` selected units there is one line per destination, `LINE_CAP` at most.

const SLICE: int = 80                ## markers placed per frame; a larger selection takes turns
const LINE_CAP: int = 8
const LINE_REFRESH_S: float = 0.1
const LINE_SEGMENTS: int = 16
const LINE_W: float = 1.5
const LIFT_M: float = 2.0
const RING_POINTS: int = 32
const RING_INNER: float = 0.86
const MARK_MIN_DU: float = 12.0
const BAR_GAP_DU: float = 3.0
const SAME_PLACE_M: float = 20.0     ## destinations this close share a line


class Line:
	var from_id: int = 0             ## 0 = a shared line from the middle of its units
	var from: Vector3 = Vector3.ZERO
	var to: Vector3 = Vector3.ZERO
	var color: Color = Color.WHITE
	var units: int = 0
	var points: PackedVector3Array = PackedVector3Array()


var rings: MultiMesh = null
var bars: MultiMesh = null

var _ids: PackedInt32Array = PackedInt32Array()
var _shown: PackedByteArray = PackedByteArray()
var _next: int = 0
var _lines: Array[Line] = []
var _line_age: float = LINE_REFRESH_S


func _init() -> void:
	rings = _multi(_ring_mesh(UiTokens.RELATION_SELF))
	bars = _multi(_bar_mesh(UiTokens.UI_OK))


## Once per frame. A changed selection is placed whole; after that `SLICE` markers move each frame.
func update(picker: CommandPicker, ids: PackedInt32Array, orders: CommandOrders, delta: float) -> void:
	var fresh: bool = ids != _ids
	if fresh:
		_ids = ids.duplicate()
		rings.instance_count = _ids.size()
		bars.instance_count = _ids.size()
		var _r: int = _shown.resize(_ids.size())
		_next = 0
	var n: int = _ids.size() if fresh else mini(SLICE, _ids.size())
	for _i: int in n:
		_place(picker, _next)
		_next = (_next + 1) % _ids.size()
	_line_age += delta
	if fresh or _line_age >= LINE_REFRESH_S:
		_line_age = 0.0
		_rebuild(picker, orders)


func draw(on: CanvasItem, picker: CommandPicker) -> void:
	if _ids.is_empty():
		return
	on.draw_multimesh(rings, null)
	on.draw_multimesh(bars, null)
	var v: SimView = picker.controller.view()
	for line: Line in _lines:
		if line.from_id != 0 and v.alive(line.from_id):
			line.points[0] = v.pos(line.from_id)
		var segments: PackedVector2Array = PackedVector2Array()
		for i: int in range(1, line.points.size()):
			if picker.on_screen(line.points[i - 1]) and picker.on_screen(line.points[i]):
				var _a: bool = segments.append(picker.screen_of(line.points[i - 1]))
				var _b: bool = segments.append(picker.screen_of(line.points[i]))
		if not segments.is_empty():
			on.draw_multiline(segments, line.color, LINE_W)
		_flag(on, picker, line.points[line.points.size() - 1])


## Markers on screen now.
func marked() -> int:
	return _shown.count(1)


func line_count() -> int:
	return _lines.size()


func _place(picker: CommandPicker, i: int) -> void:
	var v: SimView = picker.controller.view()
	var id: int = _ids[i]
	var ring: Transform2D = Transform2D(Vector2.ZERO, Vector2.ZERO, Vector2.ZERO)
	var bar: Transform2D = ring
	_shown[i] = 0
	if v.alive(id):
		var p: Vector3 = picker.anchor(id)
		if picker.on_screen(p):
			_shown[i] = 1
			var at: Vector2 = picker.screen_of(p)
			var r: float = maxf(MARK_MIN_DU, picker.screen_radius(p, v.radius(id)))
			ring = Transform2D(Vector2(r, 0.0), Vector2(0.0, r), at)
			bar = Transform2D(Vector2(2.0 * r * v.hp01(id), 0.0), Vector2(0.0, BAR_GAP_DU), at + Vector2(-r, r + BAR_GAP_DU))
	rings.set_instance_transform_2d(i, ring)
	bars.set_instance_transform_2d(i, bar)


func _rebuild(picker: CommandPicker, orders: CommandOrders) -> void:
	_lines.clear()
	var v: SimView = picker.controller.view()
	var each: bool = _ids.size() <= LINE_CAP
	var shared: Dictionary[Vector4i, Line] = {}
	for id: int in _ids:
		if not v.alive(id):
			continue
		var at: Vector3 = v.pos(id)
		if orders != null and orders.rally.has(id):
			_add(shared, each, id, at, orders.rally[id], 0, UiTokens.UI_ACCENT)
		var o: OrderSpec = v.order_head(id)
		if o == null:
			continue
		var to: Vector3 = o.point
		var target: int = 0
		if o.target != 0 and v.alive(o.target):
			to = v.pos(o.target)
			target = o.target
		if to != Vector3.ZERO:
			_add(shared, each, id, at, to, target, UiTokens.UI_DANGER if o.kind == OrderSpec.Kind.ATTACK else UiTokens.UI_OK)
	if not each:
		_lines.sort_custom(func(a: Line, b: Line) -> bool: return a.units > b.units)
		var _n: int = _lines.resize(mini(_lines.size(), LINE_CAP))
	for line: Line in _lines:
		if line.from_id == 0:
			line.from /= float(line.units)
		_sample(picker, line)


func _add(shared: Dictionary[Vector4i, Line], each: bool, id: int, from: Vector3, to: Vector3, target: int, color: Color) -> void:
	var cell: Vector3 = (to / SAME_PLACE_M).round()
	var key: Vector4i = Vector4i(target, 0, 0, color.to_rgba32()) if target != 0 \
			else Vector4i(int(cell.x), int(cell.y), int(cell.z), color.to_rgba32())
	var line: Line = null if each else shared.get(key)
	if line == null:
		line = Line.new()
		line.from_id = id if each else 0
		line.to = to
		line.color = color
		_lines.append(line)
		if not each:
			shared[key] = line
	line.from = line.from + from
	line.units += 1


## The ground points between the two ends; the last is the destination (its flag).
func _sample(picker: CommandPicker, line: Line) -> void:
	var a: Vector3 = line.from.normalized()
	var b: Vector3 = line.to.normalized()
	var _a: bool = line.points.append(line.from if line.from_id != 0 else picker.on_terrain(a, LIFT_M))
	var apart: bool = a.angle_to(b) >= 0.0001
	for i: int in range(1, LINE_SEGMENTS + 1):
		var dir: Vector3 = a.slerp(b, float(i) / LINE_SEGMENTS) if apart else b
		var _b: bool = line.points.append(picker.on_terrain(dir, LIFT_M))


func _flag(on: CanvasItem, picker: CommandPicker, p: Vector3) -> void:
	if picker.on_screen(p):
		var s: Vector2 = picker.screen_of(p)
		on.draw_line(s, s + Vector2(0.0, -16.0), UiTokens.UI_TEXT, 2.0)
		on.draw_colored_polygon(PackedVector2Array([s + Vector2(0.0, -16.0), s + Vector2(12.0, -12.0), s + Vector2(0.0, -8.0)]),
				UiTokens.UI_ACCENT)


static func _multi(mesh: ArrayMesh) -> MultiMesh:
	var m: MultiMesh = MultiMesh.new()
	m.transform_format = MultiMesh.TRANSFORM_2D
	m.mesh = mesh
	return m


static func _ring_mesh(color: Color) -> ArrayMesh:
	var points: PackedVector2Array = PackedVector2Array()
	for i: int in RING_POINTS:
		var a: Vector2 = Vector2.from_angle(TAU * float(i) / RING_POINTS)
		var b: Vector2 = Vector2.from_angle(TAU * float(i + 1) / RING_POINTS)
		points.append_array([a, b, a * RING_INNER, b, b * RING_INNER, a * RING_INNER])
	return _mesh(points, color)


static func _bar_mesh(color: Color) -> ArrayMesh:
	return _mesh(PackedVector2Array([Vector2.ZERO, Vector2(1.0, 0.0), Vector2(1.0, 1.0),
			Vector2.ZERO, Vector2(1.0, 1.0), Vector2(0.0, 1.0)]), color)


static func _mesh(points: PackedVector2Array, color: Color) -> ArrayMesh:
	var colors: PackedColorArray = PackedColorArray()
	var _n: int = colors.resize(points.size())
	colors.fill(color)
	var arrays: Array = []
	var _m: int = arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
