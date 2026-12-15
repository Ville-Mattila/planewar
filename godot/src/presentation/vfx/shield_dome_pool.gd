class_name ShieldDomePool
extends Node3D
## `vfx_shield_dome` (07 s6, ART-17): up to `MAX_DOMES` (8) sphere meshes with the `shield_dome` shader (fresnel, hex
## scroll, 4 impact ripples). Also the Core's integrated shield: the caller maps the Core def to its dome radius like
## any Shield Projector (no new VFX id). The camera switch: front faces from outside, back faces only while the camera
## is inside the dome (`camera_inside`, decided per frame by `is_inside`, with a small hysteresis band so a camera
## on the surface does not flicker). Alpha is capped at `max_alpha` (0.25 on mobile). Reduced motion stops the hex scroll
## and holds ripples at a fixed mid-expansion age.

const MAX_DOMES: int = 8
const RIPPLES: int = 4
const RIPPLE_S: float = 0.8
const INSIDE_HYSTERESIS_M: float = 1.0
const MAX_ALPHA_PC: float = 0.25
const MAX_ALPHA_MOBILE: float = 0.25
const STATIC_RIPPLE_AGE: float = 0.4
const HEX_SPEED: float = 0.05

var reduced_motion: bool = false
var mobile: bool = false
var shown: int = 0

var _nodes: Array[MeshInstance3D] = []
var _mats: Array[ShaderMaterial] = []
var _key: PackedInt32Array = PackedInt32Array()
var _center: PackedVector3Array = PackedVector3Array()
var _radius: PackedFloat32Array = PackedFloat32Array()
var _inside: PackedByteArray = PackedByteArray()
var _rip_dir: Array[PackedVector3Array] = []
var _rip_age: Array[PackedFloat32Array] = []
var _in_use: PackedByteArray = PackedByteArray()
var _uni: PackedVector4Array = PackedVector4Array()   ## scratch ripple uniform, reused for every dome
var _seen: PackedInt32Array = PackedInt32Array()      ## scratch for `sync`


func setup() -> void:
	var sph: SphereMesh = SphereMesh.new()
	sph.radial_segments = 24
	sph.rings = 12
	sph.radius = 1.0
	sph.height = 2.0
	var shader: Shader = load("res://src/presentation/shaders/shield_dome.gdshader")
	MoonLight.ensure_globals()
	var _r0: int = _uni.resize(RIPPLES)
	var _r: int = _key.resize(MAX_DOMES)
	var _r2: int = _center.resize(MAX_DOMES)
	var _r3: int = _radius.resize(MAX_DOMES)
	var _r4: int = _inside.resize(MAX_DOMES)
	var _r5: int = _in_use.resize(MAX_DOMES)
	_in_use.fill(0)
	_inside.fill(0)
	for i: int in MAX_DOMES:
		var n: MeshInstance3D = MeshInstance3D.new()
		n.mesh = sph
		n.visible = false
		n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var m: ShaderMaterial = ShaderMaterial.new()
		m.shader = shader
		n.material_override = m
		add_child(n)
		_nodes.append(n)
		_mats.append(m)
		var dirs: PackedVector3Array = PackedVector3Array()
		var _r6: int = dirs.resize(RIPPLES)
		var ages: PackedFloat32Array = PackedFloat32Array()
		var _r7: int = ages.resize(RIPPLES)
		ages.fill(-1.0)
		_rip_dir.append(dirs)
		_rip_age.append(ages)


## True when `cam` is inside the sphere (`center`, `radius`); `was_inside` adds `INSIDE_HYSTERESIS_M` so the switch
## does not flicker on the surface.
static func is_inside(cam: Vector3, center: Vector3, radius: float, was_inside: bool = false) -> bool:
	var margin: float = INSIDE_HYSTERESIS_M if was_inside else -INSIDE_HYSTERESIS_M
	return cam.distance_to(center) < radius + margin


func capacity() -> int:
	return _nodes.size()


func visible_count() -> int:
	var c: int = 0
	for n: MeshInstance3D in _nodes:
		if n.visible:
			c += 1
	return c


## The dome node showing `key` (entity id), or null.
func dome_for(key: int) -> MeshInstance3D:
	var i: int = _slot_of(key)
	return _nodes[i] if i >= 0 else null


## Material of the dome slot showing `key`, or null.
func material_for_key(key: int) -> ShaderMaterial:
	var i: int = _slot_of(key)
	return _mats[i] if i >= 0 else null


func _slot_of(key: int) -> int:
	for i: int in MAX_DOMES:
		if _in_use[i] != 0 and _key[i] == key:
			return i
	return -1


## Shows or moves the dome of `key` (strength 0..1 = charge fraction); false when all 8 slots are taken.
func show_dome(key: int, center: Vector3, radius: float, strength: float) -> bool:
	var i: int = _slot_of(key)
	if i < 0:
		for j: int in MAX_DOMES:
			if _in_use[j] == 0:
				i = j
				break
	if i < 0:
		return false
	_in_use[i] = 1
	_key[i] = key
	_center[i] = center
	_radius[i] = radius
	var n: MeshInstance3D = _nodes[i]
	n.visible = true
	n.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * radius), center)
	var m: ShaderMaterial = _mats[i]
	m.set_shader_parameter(&"strength", clampf(strength, 0.0, 1.0))
	m.set_shader_parameter(&"max_alpha", MAX_ALPHA_MOBILE if mobile else MAX_ALPHA_PC)
	m.set_shader_parameter(&"hex_speed", 0.0 if reduced_motion else HEX_SPEED)
	return true


func hide_dome(key: int) -> void:
	var i: int = _slot_of(key)
	if i >= 0:
		_in_use[i] = 0
		_nodes[i].visible = false
		_rip_age[i].fill(-1.0)


## Starts an impact ripple of dome `key` at world point `hit` (the oldest ripple is reused when all 4 are live).
func ripple(key: int, hit: Vector3) -> bool:
	var i: int = _slot_of(key)
	if i < 0:
		return false
	var best: int = 0
	var ages: PackedFloat32Array = _rip_age[i]
	for r: int in RIPPLES:
		if ages[r] < 0.0:
			best = r
			break
		if ages[r] > ages[best]:
			best = r
	var dirs: PackedVector3Array = _rip_dir[i]
	dirs[best] = (hit - _center[i]).normalized()
	ages[best] = 0.0
	_rip_dir[i] = dirs
	_rip_age[i] = ages
	return true


## Camera switch and ripple ageing; call once per frame. Returns how many domes are drawn from the inside.
func update(delta: float, cam_pos: Vector3) -> int:
	var inside_n: int = 0
	for i: int in MAX_DOMES:
		if _in_use[i] == 0:
			continue
		var inside: bool = is_inside(cam_pos, _center[i], _radius[i], _inside[i] != 0)
		_inside[i] = 1 if inside else 0
		inside_n += 1 if inside else 0
		var m: ShaderMaterial = _mats[i]
		m.set_shader_parameter(&"camera_inside", 1.0 if inside else 0.0)
		m.set_shader_parameter(&"ripples", _ripple_uniform(i, delta))
	return inside_n


func _ripple_uniform(i: int, delta: float) -> PackedVector4Array:
	var out: PackedVector4Array = _uni
	var ages: PackedFloat32Array = _rip_age[i]
	var dirs: PackedVector3Array = _rip_dir[i]
	for r: int in RIPPLES:
		if ages[r] < 0.0:
			out[r] = Vector4(0.0, 1.0, 0.0, -1.0)
			continue
		ages[r] += delta
		if ages[r] >= RIPPLE_S:
			ages[r] = -1.0
			out[r] = Vector4(0.0, 1.0, 0.0, -1.0)
			continue
		var w: float = STATIC_RIPPLE_AGE if reduced_motion else ages[r] / RIPPLE_S
		out[r] = Vector4(dirs[r].x, dirs[r].y, dirs[r].z, w)
	_rip_age[i] = ages
	return out


## Shows a dome for every entity in `ids` whose def has a dome radius in `radius_by_def` (Core and Shield Projector) and
## whose `shield01` is above 0; hides the rest. Returns domes shown.
func sync(view: SimView, ids: PackedInt32Array, radius_by_def: Dictionary) -> int:
	var seen: PackedInt32Array = _seen
	var _rs: int = seen.resize(0)
	for id: int in ids:
		var d: int = view.def_id(id)
		if not radius_by_def.has(d):
			continue
		var s: float = view.shield01(id)
		if s <= 0.0:
			continue
		var r: float = radius_by_def[d]
		if show_dome(id, view.pos(id), r, s):
			var _a: bool = seen.push_back(id)
	for i: int in MAX_DOMES:
		if _in_use[i] != 0 and not seen.has(_key[i]):
			hide_dome(_key[i])
	shown = seen.size()
	return shown
