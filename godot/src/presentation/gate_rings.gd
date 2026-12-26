class_name GateRings extends Node3D
## The gates of a fly-through objective (02 s16.2 REACH_GATES): an upright torus of the gate's radius at each place. The
## next one is thick and carries four pointers (shape, not colour alone), later ones are thin, passed ones are gone. While
## the next gate is out of view an arrow sits at the screen edge. Meshes are made once; a frame allocates nothing.

const THIN: float = 0.012          ## tube radius as a share of the gate radius
const THICK: float = 0.05
const RINGS: int = 48
const SIDES: int = 4
const POINTER: float = 0.22        ## pointer length as a share of the gate radius
const MARGIN_PX: float = 40.0
const ARROW_PX: float = 18.0
const NEXT_COLOUR: Color = Color(1.0, 0.82, 0.25)
const LATER_COLOUR: Color = Color(0.55, 0.7, 0.85)

var marker: Polygon2D = null
var _rings: Array[MeshInstance3D] = []
var _thin: TorusMesh = null
var _thick: TorusMesh = null
var _next: int = 0


func _init() -> void:
	var layer: CanvasLayer = CanvasLayer.new()
	add_child(layer)
	marker = Polygon2D.new()
	marker.polygon = PackedVector2Array([Vector2(ARROW_PX, 0), Vector2(-ARROW_PX, -ARROW_PX), Vector2(-ARROW_PX * 0.4, 0),
			Vector2(-ARROW_PX, ARROW_PX)])
	marker.color = NEXT_COLOUR
	marker.visible = false
	layer.add_child(marker)


## `points` are world positions in fly order.
func set_gates(points: PackedVector3Array, radius_m: float) -> void:
	for r: MeshInstance3D in _rings:
		remove_child(r)
		r.queue_free()
	_rings.clear()
	_thin = _torus(radius_m, THIN, LATER_COLOUR)
	_thick = _torus(radius_m, THICK, NEXT_COLOUR)
	var pointer: PrismMesh = PrismMesh.new()
	pointer.size = Vector3(radius_m * POINTER, radius_m * POINTER, radius_m * THICK)
	pointer.material = _thick.material
	for i: int in points.size():
		var node: MeshInstance3D = MeshInstance3D.new()
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.transform = Transform3D(_upright(points, i), points[i])
		var marks: Node3D = Node3D.new()
		node.add_child(marks)
		for k: int in SIDES:
			var mark: MeshInstance3D = MeshInstance3D.new()
			mark.mesh = pointer
			mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var turn: float = TAU * float(k) / float(SIDES)
			# In the ring's plane (its X / Z), the prism's tip (+Y) toward the centre.
			var out: Vector3 = Vector3(cos(turn), 0.0, sin(turn))
			mark.transform = Transform3D(Basis(out.cross(Vector3.UP), -out, Vector3.UP), out * radius_m * (1.0 - POINTER))
			marks.add_child(mark)
		add_child(node)
		_rings.append(node)
	set_next(0)


func set_next(i: int) -> void:
	_next = i
	for n: int in _rings.size():
		_rings[n].visible = n >= i
		_rings[n].mesh = _thick if n == i else _thin
		(_rings[n].get_child(0) as Node3D).visible = n == i


func ring(i: int) -> MeshInstance3D:
	return _rings[i]


## Call once a frame with the camera that draws the view.
func update_marker(camera: Camera3D) -> void:
	if _next >= _rings.size():
		marker.visible = false
		return
	var at: Vector3 = _rings[_next].position
	var size: Vector2 = camera.get_viewport().get_visible_rect().size
	var local: Vector3 = camera.global_transform.affine_inverse() * at
	if local.z < 0.0 and Rect2(Vector2.ZERO, size).has_point(camera.unproject_position(at)):
		marker.visible = false
		return
	marker.visible = true
	marker.position = edge_point(local, size)
	marker.rotation = (marker.position - size * 0.5).angle()


## The point MARGIN_PX inside the screen edge toward `local` (camera space: -Z ahead); straight down when dead behind.
static func edge_point(local: Vector3, size: Vector2) -> Vector2:
	var dir: Vector2 = Vector2(local.x, -local.y)
	if dir.length_squared() < 1e-6:
		dir = Vector2(0.0, 1.0)
	var half: Vector2 = size * 0.5 - Vector2(MARGIN_PX, MARGIN_PX)
	var scale_x: float = half.x / absf(dir.x) if dir.x != 0.0 else INF
	var scale_y: float = half.y / absf(dir.y) if dir.y != 0.0 else INF
	return size * 0.5 + dir * minf(scale_x, scale_y)


static func _torus(radius_m: float, tube: float, colour: Color) -> TorusMesh:
	var mesh: TorusMesh = TorusMesh.new()
	mesh.outer_radius = radius_m
	mesh.inner_radius = radius_m * (1.0 - 2.0 * tube)
	mesh.rings = RINGS
	mesh.ring_segments = SIDES
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = colour
	mesh.material = mat
	return mesh


# The torus axis (+Y) along the flight path, level with the ground, so the ring stands upright and faces the pilot.
static func _upright(points: PackedVector3Array, i: int) -> Basis:
	var up: Vector3 = points[i].normalized()
	var along: Vector3 = points[mini(i + 1, points.size() - 1)] - points[maxi(i - 1, 0)]
	along -= up * along.dot(up)
	if along.length_squared() < 1.0:
		along = up.cross(Vector3.RIGHT if absf(up.x) < 0.9 else Vector3.FORWARD)
	along = along.normalized()
	var side: Vector3 = up.cross(along).normalized()
	return Basis(side, along, side.cross(along))
