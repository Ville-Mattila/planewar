class_name SmokePuffPool
extends MultiMeshPool
## Ring-buffer puff pool of `vfx_smoke_trail` (07 s6, ART-17): `CAPACITY` puffs in one MultiMesh draw (tier `puff_cap`,
## LOW 100), one puff per `EMIT_PERIOD_S` per damaged ship, life `LIFE_S`. Damage step from `VfxRouter.smoke_step`
## (`smoke_hp01` 0.75 / 0.5 / 0.25, R0 C2-31): light grey, dark, black plus fire at the start of the puff's life. The
## oldest puff is recycled when the ring is full. Puff state lives in packed arrays; no per-puff objects.

const CAPACITY: int = 300
const LIFE_S: float = 1.6
const EMIT_PERIOD_S: float = 0.08
const FIRE_S: float = 0.3
const RISE_MPS: float = 3.0
const BASE_SIZE_M: float = 4.0
const MAX_ALPHA: float = 0.6
const EMIT_RANGE_M: float = 1500.0
const SIZE_MULT: PackedFloat32Array = [0.6, 1.0, 1.6]
const SMOKE_COLORS: PackedColorArray = [Color(0.72, 0.73, 0.76), Color(0.28, 0.29, 0.32), Color(0.05, 0.05, 0.06)]
const FIRE_COLOR: Color = Color(1.0, 0.55, 0.2)

var emitted: int = 0

var _pos: PackedVector3Array = PackedVector3Array()
var _up: PackedVector3Array = PackedVector3Array()
var _age: PackedFloat32Array = PackedFloat32Array()
var _step: PackedByteArray = PackedByteArray()
var _next: int = 0
var _cap: int = 0
var _live: int = 0
var _since: float = 0.0


func setup_puffs(p_capacity: int = CAPACITY) -> void:
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2.ONE
	setup(quad, PoolMaterials.puff_material(), p_capacity)
	var _r1: int = _pos.resize(p_capacity)
	var _r2: int = _up.resize(p_capacity)
	var _r3: int = _age.resize(p_capacity)
	var _r4: int = _step.resize(p_capacity)
	_cap = p_capacity
	_age.fill(LIFE_S)


func live_count() -> int:
	return _live


## Live ring size (tier `puff_cap`, ART-19): at most the allocated capacity; puffs past the new size age out.
func set_live_cap(n: int) -> void:
	_cap = clampi(n, 1, capacity)
	_next = _next % _cap


func live_cap() -> int:
	return _cap


## One puff at `pos` for damage `step` (1..3).
func emit(pos: Vector3, step: int) -> void:
	var i: int = _next
	_next = (_next + 1) % _cap
	_pos[i] = pos
	_up[i] = pos.normalized()
	_age[i] = 0.0
	_step[i] = clampi(step, 1, SMOKE_COLORS.size())
	emitted += 1


## Emits one puff per damaged ship in `ids` every `EMIT_PERIOD_S`, within `EMIT_RANGE_M` of `cam_pos`. Returns the
## puffs emitted by this call.
func observe(view: SimView, ids: PackedInt32Array, cam_pos: Vector3, delta: float, thresholds: PackedFloat32Array) -> int:
	_since += delta
	if _since < EMIT_PERIOD_S:
		return 0
	_since = fmod(_since, EMIT_PERIOD_S)
	var n: int = 0
	for id: int in ids:
		var step: int = VfxRouter.smoke_step(view.hp01(id), thresholds)
		if step == 0 or not view.alive(id):
			continue
		var p: Vector3 = view.pos(id)
		if p.distance_squared_to(cam_pos) > EMIT_RANGE_M * EMIT_RANGE_M:
			continue
		emit(p, step)
		n += 1
	return n


## Ages every puff, rebuilds the MultiMesh instances of the live ones.
func update(delta: float) -> void:
	begin()
	_live = 0
	for i: int in capacity:
		if _age[i] >= LIFE_S:
			continue
		_age[i] += delta
		var t: float = _age[i] / LIFE_S
		if t >= 1.0:
			continue
		_live += 1
		var step: int = _step[i]
		var size: float = BASE_SIZE_M * SIZE_MULT[step - 1] * (0.5 + t)
		var col: Color = SMOKE_COLORS[step - 1]
		if step == SMOKE_COLORS.size() and _age[i] < FIRE_S:
			col = col.lerp(FIRE_COLOR, 1.0 - _age[i] / FIRE_S)
		col.a = MAX_ALPHA * (1.0 - t)
		var xf: Transform3D = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * size), _pos[i] + _up[i] * (RISE_MPS * _age[i]))
		var _p: bool = push(xf, col)
	commit()
