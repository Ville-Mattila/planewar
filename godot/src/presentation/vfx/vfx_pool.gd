class_name VfxPool
extends Node3D
## Pooled one-shot effects (03 s10.1, 07 s6): a fixed set of hidden nodes created at setup, recycled oldest-first
## when the pool is full, never freed. Each effect id has one shared additive material (colour and intensity from
## `VfxCatalog`); an effect swells over its life and shrinks away over the last third. Placeholder shapes until the
## real effect scenes land. Counters let tests and the pre-warm see what happened.

const DEFAULT_CAPACITY: int = 64
const SHRINK_FRACTION: float = 0.33
const RING_TUBE: float = 0.08

var spawned_total: int = 0
var dropped: int = 0          ## spawns refused by the particle-quad budget
var quad_cap: int = 2000      ## tier `particle_quads_cap` (500 / 1,000 / 2,000, 07 s6); set from the quality tier
var last_id: StringName = &""
var counts: Dictionary = {}   ## effect id -> spawns since setup (tests, pre-warm)

var _nodes: Array[MeshInstance3D] = []
var _age: PackedFloat32Array = PackedFloat32Array()
var _life: PackedFloat32Array = PackedFloat32Array()
var _size: PackedFloat32Array = PackedFloat32Array()
var _static: PackedByteArray = PackedByteArray()   ## 1 = reduced-motion effect: constant size, fade only
var _ids: Array[StringName] = []
var _quads: PackedInt32Array = PackedInt32Array()
var _live_quads: int = 0
var _live_by_id: Dictionary = {}   ## id -> live count (kept in step with visible nodes)
var _next: int = 0
var _last_slot: int = 0
var _materials: Dictionary = {}   ## id -> ShaderMaterial
var _meshes: Array[Mesh] = []


func setup(max_effects: int = DEFAULT_CAPACITY) -> void:
	var _r1: int = _meshes.resize(4)
	var sph: SphereMesh = SphereMesh.new()
	sph.radial_segments = 8
	sph.rings = 4
	_meshes[VfxCatalog.Shape.SPHERE] = sph
	var ring: TorusMesh = TorusMesh.new()
	ring.inner_radius = 1.0 - RING_TUBE
	ring.outer_radius = 1.0
	ring.rings = 12
	ring.ring_segments = 4
	_meshes[VfxCatalog.Shape.RING] = ring
	var cone: CylinderMesh = CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 0.5
	cone.radial_segments = 8
	cone.rings = 1
	_meshes[VfxCatalog.Shape.CONE] = cone
	_meshes[VfxCatalog.Shape.QUAD] = PlaceholderMeshes.crossed_quads()
	for i: int in max_effects:
		var n: MeshInstance3D = MeshInstance3D.new()
		n.visible = false
		n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(n)
		_nodes.append(n)
	var _r2: int = _age.resize(max_effects)
	var _r3: int = _life.resize(max_effects)
	var _r4: int = _size.resize(max_effects)
	var _r5: int = _quads.resize(max_effects)
	var _r7: int = _static.resize(max_effects)
	_static.fill(0)
	var _r6: int = _ids.resize(max_effects)
	_quads.fill(0)
	_life.fill(0.0)


func capacity() -> int:
	return _nodes.size()


func active_count() -> int:
	var c: int = 0
	for i: int in _nodes.size():
		if _nodes[i].visible:
			c += 1
	return c


## The shared material of an effect id (also what the pre-warm touches).
func material_for(id: StringName) -> ShaderMaterial:
	if _materials.has(id):
		return _materials[id]
	var m: ShaderMaterial = PoolMaterials.make_additive()
	m.set_shader_parameter(&"tint", VfxCatalog.color(id))
	m.set_shader_parameter(&"intensity", VfxCatalog.intensity(id))
	_materials[id] = m
	return m


## Live particle quads (the sum of `VfxBudget.quads` over live effects); never above `quad_cap`.
func live_quads() -> int:
	return _live_quads


## Live effects of one id.
func live_of(id: StringName) -> int:
	var c: int = _live_by_id.get(id, 0)
	return c


## Slot for a new `id`: at its live cap the oldest live effect of that id is recycled, else the ring's next slot.
func _slot_for(id: StringName) -> int:
	if live_of(id) >= VfxBudget.cap(id):
		var best: int = -1
		for i: int in _nodes.size():
			if _nodes[i].visible and _ids[i] == id and (best < 0 or _age[i] > _age[best]):
				best = i
		if best >= 0:
			return best
	var i2: int = _next
	_next = (_next + 1) % _nodes.size()
	return i2


## Spawns effect `id` at `pos` (world), `scale` multiplies its catalog size; false for an unknown id or when the
## per-id cap recycles nothing and the particle-quad budget is full.
func spawn(id: StringName, pos: Vector3, scale_mult: float = 1.0, up: Vector3 = Vector3.ZERO) -> bool:
	if not VfxCatalog.has(id) or _nodes.is_empty():
		return false
	var i: int = _claim(id)
	if i < 0:
		return false
	var n: MeshInstance3D = _nodes[i]
	n.mesh = _meshes[VfxCatalog.shape(id)]
	n.material_override = material_for(id)
	_life[i] = VfxCatalog.life_s(id)
	_size[i] = VfxCatalog.size_m(id) * scale_mult
	var u: Vector3 = up if up != Vector3.ZERO else pos.normalized()
	var ref: Vector3 = Vector3.FORWARD if absf(u.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT
	var x: Vector3 = u.cross(ref).normalized()
	n.transform = Transform3D(Basis(x, u, x.cross(u)).scaled(Vector3.ONE * _size[i] * 0.1), pos)
	_static[i] = 0
	_finish_spawn(i, id)
	return true


## Reduced-motion variant of `spawn` (ART-17): the effect keeps its final size for `life_s` and only fades away over
## the last third, no swell. 06 s10 / 07 s6 (possess pulse: static ring for 0.3 s).
func spawn_static(id: StringName, pos: Vector3, life_s: float, scale_mult: float = 1.0, up: Vector3 = Vector3.ZERO) -> bool:
	if not spawn(id, pos, scale_mult, up):
		return false
	var i: int = _last_slot
	_life[i] = life_s
	_static[i] = 1
	return true


## Spawns a stretched effect (rail beam, tether) between two world points, `width_m` wide.
func spawn_span(id: StringName, from: Vector3, to: Vector3, width_m: float) -> bool:
	if not VfxCatalog.has(id) or _nodes.is_empty():
		return false
	var i: int = _claim(id)
	if i < 0:
		return false
	var d: Vector3 = to - from
	var len_m: float = maxf(d.length(), 0.001)
	var z: Vector3 = d / len_m
	var ref: Vector3 = Vector3.UP if absf(z.dot(Vector3.UP)) < 0.9 else Vector3.RIGHT
	var x: Vector3 = z.cross(ref).normalized()
	var n: MeshInstance3D = _nodes[i]
	n.mesh = _meshes[VfxCatalog.shape(id)]
	n.material_override = material_for(id)
	_life[i] = VfxCatalog.life_s(id)
	_static[i] = 0
	_size[i] = -1.0   ## marks a span: `update` leaves its stretched basis alone
	n.transform = Transform3D(Basis(x * width_m, x.cross(z) * width_m, z * len_m), (from + to) * 0.5)
	_finish_spawn(i, id)
	return true


## Picks the slot for `id` and charges its quads; -1 when the budget cannot take it.
func _claim(id: StringName) -> int:
	var i: int = _slot_for(id)
	var q: int = VfxBudget.quads(id)
	var freed: int = _quads[i] if _nodes[i].visible else 0
	if _live_quads - freed + q > quad_cap:
		dropped += 1
		return -1
	_live_quads += q - freed
	if _nodes[i].visible:
		_bump(_ids[i], -1)
	_bump(id, 1)
	_quads[i] = q
	_ids[i] = id
	_age[i] = 0.0
	return i


func _bump(id: StringName, by: int) -> void:
	var c: int = _live_by_id.get(id, 0)
	_live_by_id[id] = c + by


func _finish_spawn(i: int, id: StringName) -> void:
	_last_slot = i
	_nodes[i].visible = true
	spawned_total += 1
	last_id = id
	var prior: int = counts.get(id, 0)
	counts[id] = prior + 1


## Hides every live effect (after the pre-warm).
func clear() -> void:
	for n: MeshInstance3D in _nodes:
		n.visible = false
	_live_quads = 0
	_live_by_id.clear()
	_quads.fill(0)


## Advances every live effect by `delta` seconds.
func update(delta: float) -> void:
	for i: int in _nodes.size():
		var n: MeshInstance3D = _nodes[i]
		if not n.visible:
			continue
		_age[i] += delta
		var t: float = _age[i] / maxf(_life[i], 0.001)
		if t >= 1.0:
			n.visible = false
			_live_quads -= _quads[i]
			_bump(_ids[i], -1)
			_quads[i] = 0
			continue
		if _size[i] < 0.0:
			continue   ## a span keeps its stretched basis until it expires
		var grow: float = 1.0 if _static[i] != 0 else 0.1 + 0.9 * sqrt(t)
		var fade: float = 1.0 if t < 1.0 - SHRINK_FRACTION else (1.0 - t) / SHRINK_FRACTION
		n.scale = Vector3.ONE * (_size[i] * grow * fade)
