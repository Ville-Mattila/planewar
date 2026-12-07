class_name DebrisPool
extends Node3D
## `vfx_debris` (07 s6): up to 200 ballistic chunks in three MultiMeshes (three chunk meshes), CPU-integrated with
## analytic gravity, no physics engine (ADR-06 allowance): pos = p0 + v t - up g t^2 / 2 along the launch point's radial. A
## chunk never sinks below its launch radius (it rests on the ground) and shrinks away over the last part of its
## life. The ring recycles the oldest chunk when full. Chunks are not charged to `VfxPool.quad_cap` (07 s5.3 puts debris in the MultiMesh row); the 200 cap is their own.

const CAPACITY: int = 200
const KINDS: int = 3
const LIFE_S: float = 1.2
const GRAVITY_MPS2: float = 6.0   ## rules.json `gravity` (R0 B.1); the app may override after loading content
const SPEED_MPS: float = 30.0
const UP_SPEED_MPS: float = 25.0
const SIZE_M: float = 1.2
const SPIN_RAD_PER_S: float = 4.0
const FADE_FRACTION: float = 0.25
const SEED: int = 160016

var gravity_mps2: float = GRAVITY_MPS2
var spawned_total: int = 0

var _pools: Array[MultiMeshPool] = []
var _p0: PackedVector3Array = PackedVector3Array()
var _v0: PackedVector3Array = PackedVector3Array()
var _age: PackedFloat32Array = PackedFloat32Array()
var _rest_r: PackedFloat32Array = PackedFloat32Array()
var _kind: PackedInt32Array = PackedInt32Array()
var _next: int = 0
var _live: int = 0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _tint: Color = Color.WHITE


func setup(p_capacity: int = CAPACITY) -> void:
	_rng.seed = SEED
	_tint = VfxCatalog.color(&"vfx_debris")
	var meshes: Array[Mesh] = [_box(Vector3(1.0, 0.6, 0.8)), _box(Vector3(0.5, 0.5, 1.6)), _box(Vector3(1.6, 0.2, 1.2))]
	for k: int in KINDS:
		var p: MultiMeshPool = MultiMeshPool.new()
		p.setup(meshes[k], PoolMaterials.far_material(), p_capacity)
		add_child(p)
		_pools.append(p)
	var _r1: int = _p0.resize(p_capacity)
	var _r2: int = _v0.resize(p_capacity)
	var _r3: int = _age.resize(p_capacity)
	var _r4: int = _rest_r.resize(p_capacity)
	var _r5: int = _kind.resize(p_capacity)
	_age.fill(-1.0)


func capacity() -> int:
	return _age.size()


## Chunks alive after the last `update` (one particle quad each).
func live_count() -> int:
	return _live


## Throws `n` chunks from `pos` (world) with surface normal `up`; `power` scales the throw speed.
func burst(pos: Vector3, up: Vector3, n: int, power: float = 1.0) -> void:
	if _age.is_empty():
		return
	var u: Vector3 = up if up != Vector3.ZERO else pos.normalized()
	var ref: Vector3 = Vector3.FORWARD if absf(u.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT
	var x: Vector3 = u.cross(ref).normalized()
	var z: Vector3 = x.cross(u)
	for _i: int in n:
		var i: int = _next
		_next = (_next + 1) % _age.size()
		var a: float = _rng.randf() * TAU
		var s: float = _rng.randf_range(0.3, 1.0) * SPEED_MPS * power
		_p0[i] = pos
		_v0[i] = (x * cos(a) + z * sin(a)) * s + u * (_rng.randf_range(0.4, 1.0) * UP_SPEED_MPS * power)
		_age[i] = 0.0
		_rest_r[i] = pos.length()
		_kind[i] = _rng.randi() % KINDS
		spawned_total += 1


## Advances every live chunk by `delta` and refills the three MultiMeshes.
func update(delta: float) -> void:
	for p: MultiMeshPool in _pools:
		p.begin()
	_live = 0
	for i: int in _age.size():
		if _age[i] < 0.0:
			continue
		_age[i] += delta
		var t: float = _age[i] / LIFE_S
		if t >= 1.0:
			_age[i] = -1.0
			continue
		_live += 1
		var fade: float = 1.0 if t < 1.0 - FADE_FRACTION else (1.0 - t) / FADE_FRACTION
		var axis: Vector3 = _v0[i].normalized()
		var b: Basis = Basis(axis, _age[i] * SPIN_RAD_PER_S).scaled(Vector3.ONE * SIZE_M * fade)
		var _ok: bool = _pools[_kind[i]].push(Transform3D(b, position_at(i, _age[i])), _tint)
	for p: MultiMeshPool in _pools:
		p.commit()


## Analytic position of chunk `i` at age `t`, clamped to the launch radius.
func position_at(i: int, t: float) -> Vector3:
	var p0: Vector3 = _p0[i]
	var p: Vector3 = p0 + _v0[i] * t - p0.normalized() * (0.5 * gravity_mps2 * t * t)
	var r: float = p.length()
	if r < _rest_r[i]:
		p = p * (_rest_r[i] / maxf(r, 0.001))
	return p


func instance_total() -> int:
	var n: int = 0
	for p: MultiMeshPool in _pools:
		n += p.count
	return n


func _box(size: Vector3) -> Mesh:
	var m: BoxMesh = BoxMesh.new()
	m.size = size
	return m
