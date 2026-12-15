class_name SpanBeamPool
extends Node3D
## Immediate-mode additive cylinder spans (07 s6, ART-17): `vfx_dock_beam` (three tones, fuel / ammo / repair) and
## `vfx_tether` (grey). `begin()`, `add()` per span, `commit()` once per frame; at most `MAX_SPANS` (8) are drawn, the
## rest are dropped. The stripe mask scrolls along the span (`SCROLL_UV_S`), frozen under reduced motion. Nodes are
## created once at setup.

enum Tone { FUEL, AMMO, REPAIR, TETHER }

const MAX_SPANS: int = 8
const SCROLL_UV_S: float = -1.5
const STRIPE_ROWS: int = 16
const TONES: PackedColorArray = [Color("#6FD08C"), Color("#FFC857"), Color("#5CC8FF"), Color("#9AA2B1")]
const INTENSITY: PackedFloat32Array = [0.9, 0.9, 0.9, 0.8]

var reduced_motion: bool = false
var count: int = 0
var dropped: int = 0

var _nodes: Array[MeshInstance3D] = []
var _mats: Array[ShaderMaterial] = []


func setup() -> void:
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.top_radius = 0.5
	cyl.bottom_radius = 0.5
	cyl.height = 1.0
	cyl.radial_segments = 6
	cyl.rings = 1
	cyl.cap_top = false
	cyl.cap_bottom = false
	var mask: ImageTexture = ImageTexture.create_from_image(_stripe_image())
	for t: int in TONES.size():
		var m: ShaderMaterial = PoolMaterials.make_additive()
		m.set_shader_parameter(&"tint", TONES[t])
		m.set_shader_parameter(&"intensity", INTENSITY[t])
		m.set_shader_parameter(&"mask", mask)
		m.set_shader_parameter(&"use_mask", true)
		_mats.append(m)
	for i: int in MAX_SPANS:
		var n: MeshInstance3D = MeshInstance3D.new()
		n.mesh = cyl
		n.visible = false
		n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(n)
		_nodes.append(n)


static func _stripe_image() -> Image:
	var img: Image = Image.create(1, STRIPE_ROWS, false, Image.FORMAT_RGBA8)
	for y: int in STRIPE_ROWS:
		var a: float = 1.0 if y < STRIPE_ROWS >> 1 else 0.35
		img.set_pixel(0, y, Color(1.0, 1.0, 1.0, a))
	return img


func capacity() -> int:
	return _nodes.size()


func material_for(tone: int) -> ShaderMaterial:
	return _mats[clampi(tone, 0, _mats.size() - 1)]


func begin() -> void:
	count = 0


## Adds one span from `from` to `to`, `width_m` wide; false (and counted in `dropped`) past `MAX_SPANS`.
func add(from: Vector3, to: Vector3, width_m: float, tone: int) -> bool:
	if count >= _nodes.size():
		dropped += 1
		return false
	var d: Vector3 = to - from
	var len_m: float = maxf(d.length(), 0.001)
	var y: Vector3 = d / len_m
	var ref: Vector3 = Vector3.UP if absf(y.dot(Vector3.UP)) < 0.9 else Vector3.RIGHT
	var x: Vector3 = y.cross(ref).normalized()
	var n: MeshInstance3D = _nodes[count]
	n.transform = Transform3D(Basis(x * width_m, y * len_m, x.cross(y) * width_m), (from + to) * 0.5)
	var m: ShaderMaterial = material_for(tone)
	m.set_shader_parameter(&"scroll", Vector2.ZERO if reduced_motion else Vector2(0.0, SCROLL_UV_S))
	n.material_override = m
	n.visible = true
	count += 1
	return true


func commit() -> void:
	for i: int in range(count, _nodes.size()):
		_nodes[i].visible = false


func visible_count() -> int:
	var c: int = 0
	for n: MeshInstance3D in _nodes:
		if n.visible:
			c += 1
	return c
