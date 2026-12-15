class_name GhostMarkers extends Node3D
## UX-69 (06 s7.4): the world drawing of the fog ghosts: one hollow ring per `GhostTracker.Ghost`, lying on the ground at its last
## known position, alpha `GhostTracker.alpha`. A fixed pool of MeshInstance3D (never a Node per frame); each ring owns its
## unshaded alpha material. The tracker owns the rules (which ghosts, how long); this only draws them. Not a model of the unit
## (hollow = "last seen here", no extrapolation).

const POOL: int = 32
const RING_OUTER_M: float = 18.0
const RING_INNER_M: float = 14.0
const LIFT_M: float = 6.0                      ## above the ground so the ring does not z-fight the terrain
const COLOR: Color = Color(0.95, 0.35, 0.3)

var tracker: GhostTracker = null
var shown: int = 0
var _rings: Array[MeshInstance3D] = []
var _mats: Array[StandardMaterial3D] = []


func _ready() -> void:
	var mesh: TorusMesh = TorusMesh.new()
	mesh.inner_radius = RING_INNER_M
	mesh.outer_radius = RING_OUTER_M
	for i: int in POOL:
		var m: MeshInstance3D = MeshInstance3D.new()
		var mat: StandardMaterial3D = StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color = COLOR
		m.mesh = mesh
		m.material_override = mat
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		m.visible = false
		add_child(m)
		_rings.append(m)
		_mats.append(mat)


## Places one ring per live ghost (oldest first, at most POOL), hides the rest.
func update(now_s: float) -> void:
	shown = 0
	if tracker != null:
		for g: GhostTracker.Ghost in tracker.list():
			if shown >= _rings.size():
				break
			_place(shown, g, now_s)
			shown += 1
	for i: int in range(shown, _rings.size()):
		_rings[i].visible = false


func _place(i: int, g: GhostTracker.Ghost, now_s: float) -> void:
	var up: Vector3 = g.pos.normalized()
	var ref: Vector3 = Vector3.UP if absf(up.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	var x: Vector3 = ref.cross(up).normalized()
	var b: Basis = Basis(x, up, x.cross(up))   # the torus lies in its local XZ plane: local Y = up
	_rings[i].global_transform = Transform3D(b, g.pos + up * LIFT_M)
	var c: Color = COLOR
	c.a = GhostTracker.alpha(g, now_s)
	_mats[i].albedo_color = c
	_rings[i].visible = c.a > 0.0
