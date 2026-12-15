class_name VfxPool
extends Node3D
## Pooled one-shot effects (03 s10.1, 07 s5.3 / s6): a fixed set of slots created at setup, recycled oldest-first when
## the pool is full. Live effects are drawn batched (ART-43): one `VfxBatch` MultiMesh per `VfxCatalog.Shape` (<= 4
## draw items however many effects are live), one shared additive material; per-instance transform, tint (colour) and
## birth / life / mode / intensity (custom data) go into the batch once at spawn, and the shader computes the swell and
## the shrink over the last third from the pool clock. `update` only advances ages, retires expired effects and sets
## the clock. Placeholder shapes until the real effect scenes land. Counters let tests and the pre-warm see what happened.

const DEFAULT_CAPACITY: int = 64
const SHRINK_FRACTION: float = 0.33
const RING_TUBE: float = 0.08
const REBASE_S: float = 1000.0   ## the clock is rebased past this many seconds (float precision)
const MODE_SWELL: float = 0.0    ## custom data z: swell then shrink
const MODE_STATIC: float = 1.0   ## reduced motion: constant size, fade only
const MODE_SPAN: float = 2.0     ## stretched basis, no scaling

var spawned_total: int = 0
var dropped: int = 0          ## spawns refused by the particle-quad budget
var quad_cap: int = 2000      ## tier `particle_quads_cap` (500 / 1,000 / 2,000, 07 s6); set from the quality tier
var last_id: StringName = &""
var counts: Dictionary = {}   ## effect id -> spawns since setup (tests, pre-warm)

var _age: PackedFloat32Array = PackedFloat32Array()
var _life: PackedFloat32Array = PackedFloat32Array()
var _quads: PackedInt32Array = PackedInt32Array()
var _live: PackedByteArray = PackedByteArray()     ## 1 = the slot holds a live effect
var _shape: PackedInt32Array = PackedInt32Array()  ## slot -> VfxCatalog.Shape of its batch
var _dense: PackedInt32Array = PackedInt32Array()  ## slot -> instance index inside its batch
var _ids: Array[StringName] = []
var _active: int = 0
var _live_quads: int = 0
var _live_by_id: Dictionary = {}   ## id -> live count (kept in step with live slots)
var _next: int = 0
var _clock: float = 0.0
var _material: ShaderMaterial = null
var _batches: Array[VfxBatch] = []


func setup(max_effects: int = DEFAULT_CAPACITY) -> void:
	var meshes: Array[Mesh] = []
	var _r1: int = meshes.resize(4)
	var sph: SphereMesh = SphereMesh.new()
	sph.radial_segments = 8
	sph.rings = 4
	meshes[VfxCatalog.Shape.SPHERE] = sph
	var ring: TorusMesh = TorusMesh.new()
	ring.inner_radius = 1.0 - RING_TUBE
	ring.outer_radius = 1.0
	ring.rings = 12
	ring.ring_segments = 4
	meshes[VfxCatalog.Shape.RING] = ring
	var cone: CylinderMesh = CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 0.5
	cone.radial_segments = 8
	cone.rings = 1
	meshes[VfxCatalog.Shape.CONE] = cone
	meshes[VfxCatalog.Shape.QUAD] = PlaceholderMeshes.crossed_quads()
	_material = VfxBatch.make_material()
	_material.set_shader_parameter(&"shrink_fraction", SHRINK_FRACTION)
	for k: int in meshes.size():
		var b: VfxBatch = VfxBatch.new()
		b.setup_batch(meshes[k], _material, max_effects)
		add_child(b)
		_batches.append(b)
	var _r2: int = _age.resize(max_effects)
	var _r3: int = _life.resize(max_effects)
	var _r4: int = _quads.resize(max_effects)
	var _r5: int = _live.resize(max_effects)
	var _r6: int = _shape.resize(max_effects)
	var _r7: int = _dense.resize(max_effects)
	var _r8: int = _ids.resize(max_effects)
	_live.fill(0)
	_quads.fill(0)
	_life.fill(0.0)


func capacity() -> int:
	return _age.size()


func active_count() -> int:
	return _active


## The shared batch material every effect id is drawn with (also what the pre-warm touches). The id's look (tint,
## intensity) rides in each instance, so every id returns the same material.
func material_for(id: StringName) -> ShaderMaterial:
	return _material if VfxCatalog.has(id) else null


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
		for i: int in _age.size():
			if _live[i] != 0 and _ids[i] == id and (best < 0 or _age[i] > _age[best]):
				best = i
		if best >= 0:
			return best
	var i2: int = _next
	_next = (_next + 1) % _age.size()
	return i2


## Spawns effect `id` at `pos` (world), `scale` multiplies its catalog size; false for an unknown id or when the
## per-id cap recycles nothing and the particle-quad budget is full.
func spawn(id: StringName, pos: Vector3, scale_mult: float = 1.0, up: Vector3 = Vector3.ZERO) -> bool:
	return _spawn_at(id, pos, scale_mult, up, VfxCatalog.life_s(id) if VfxCatalog.has(id) else 0.0, MODE_SWELL)


## Reduced-motion variant of `spawn` (ART-17): the effect keeps its final size for `life_s` and only fades away over
## the last third, no swell. 06 s10 / 07 s6 (possess pulse: static ring for 0.3 s).
func spawn_static(id: StringName, pos: Vector3, life_s: float, scale_mult: float = 1.0, up: Vector3 = Vector3.ZERO) -> bool:
	return _spawn_at(id, pos, scale_mult, up, life_s, MODE_STATIC)


func _spawn_at(id: StringName, pos: Vector3, scale_mult: float, up: Vector3, life_s: float, mode: float) -> bool:
	if not VfxCatalog.has(id) or _age.is_empty():
		return false
	var i: int = _claim(id)
	if i < 0:
		return false
	var size: float = VfxCatalog.size_m(id) * scale_mult
	var u: Vector3 = up if up != Vector3.ZERO else pos.normalized()
	var ref: Vector3 = Vector3.FORWARD if absf(u.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT
	var x: Vector3 = u.cross(ref).normalized()
	_add(i, id, Transform3D(Basis(x, u, x.cross(u)).scaled(Vector3.ONE * size), pos), life_s, mode)
	return true


## Spawns a stretched effect (rail beam, tether) between two world points, `width_m` wide.
func spawn_span(id: StringName, from: Vector3, to: Vector3, width_m: float) -> bool:
	if not VfxCatalog.has(id) or _age.is_empty():
		return false
	var i: int = _claim(id)
	if i < 0:
		return false
	var d: Vector3 = to - from
	var len_m: float = maxf(d.length(), 0.001)
	var z: Vector3 = d / len_m
	var ref: Vector3 = Vector3.UP if absf(z.dot(Vector3.UP)) < 0.9 else Vector3.RIGHT
	var x: Vector3 = z.cross(ref).normalized()
	_add(i, id, Transform3D(Basis(x * width_m, x.cross(z) * width_m, z * len_m), (from + to) * 0.5), VfxCatalog.life_s(id), MODE_SPAN)
	return true


## Picks the slot for `id` and charges its quads; -1 when the budget cannot take it. A live slot it recycles is retired.
func _claim(id: StringName) -> int:
	var i: int = _slot_for(id)
	var q: int = VfxBudget.quads(id)
	var freed: int = _quads[i] if _live[i] != 0 else 0
	if _live_quads - freed + q > quad_cap:
		dropped += 1
		return -1
	if _live[i] != 0:
		_retire(i)
	_live_quads += q
	_bump(id, 1)
	_quads[i] = q
	_ids[i] = id
	_age[i] = 0.0
	return i


func _bump(id: StringName, by: int) -> void:
	var c: int = _live_by_id.get(id, 0)
	_live_by_id[id] = c + by


## Writes the effect of slot `i` into its shape's batch (tint in colour; birth, life, mode, intensity in custom data).
func _add(i: int, id: StringName, xf: Transform3D, life_s: float, mode: float) -> void:
	var sh: int = VfxCatalog.shape(id)
	_life[i] = life_s
	_shape[i] = sh
	_dense[i] = _batches[sh].add(i, xf, VfxCatalog.color(id), Color(_clock, life_s, mode, VfxCatalog.intensity(id)))
	_live[i] = 1
	_active += 1
	spawned_total += 1
	last_id = id
	var prior: int = counts.get(id, 0)
	counts[id] = prior + 1


## Frees slot `i`: its instance leaves the batch (the last one moves into the hole), its quads and id count return.
func _retire(i: int) -> void:
	var moved: int = _batches[_shape[i]].remove(_dense[i])
	if moved >= 0:
		_dense[moved] = _dense[i]
	_live[i] = 0
	_active -= 1
	_live_quads -= _quads[i]
	_quads[i] = 0
	_bump(_ids[i], -1)


## Hides every live effect (after the pre-warm).
func clear() -> void:
	_live.fill(0)
	_active = 0
	_clock = 0.0
	for b: VfxBatch in _batches:
		b.clear()
	_live_quads = 0
	_live_by_id.clear()
	_quads.fill(0)


## Advances every live effect by `delta` seconds: ages, retires the expired, uploads changed batches, sets the clock.
func update(delta: float) -> void:
	if _active == 0:
		_clock = 0.0   # nothing alive: restart the clock
	elif _clock > REBASE_S:
		for b: VfxBatch in _batches:   # long unbroken activity: shift clock and birth times together
			b.rebase(REBASE_S)
		_clock -= REBASE_S
	_clock += delta
	for i: int in _age.size():
		if _live[i] == 0:
			continue
		_age[i] += delta
		if _age[i] / maxf(_life[i], 0.001) >= 1.0:
			_retire(i)
	for b: VfxBatch in _batches:
		b.upload()
	if _material != null:
		_material.set_shader_parameter(&"clock", _clock)
