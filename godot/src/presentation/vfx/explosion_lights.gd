class_name ExplosionLights
extends Node3D
## Pooled `OmniLight3D` flashes for large explosions (07 s6: energy 3, 0.3 s; tier `explosion_lights` 0 / 2 / 4, ART-19).
## Nodes are allocated once for the match-start tier; `set_cap` lowers or restores the usable count at run time and a
## cap of 0 (LOW) draws no light. The oldest flash is recycled when the cap is full. Shadows are always off.

const MAX_NODES: int = 4
const ENERGY: float = 3.0
const LIFE_S: float = 0.3
const RANGE_M: float = 120.0

var cap: int = 0

var _lights: Array[OmniLight3D] = []
var _age: PackedFloat32Array = PackedFloat32Array()
var _next: int = 0


func setup(max_nodes: int = MAX_NODES) -> void:
	for i: int in max_nodes:
		var l: OmniLight3D = OmniLight3D.new()
		l.visible = false
		l.shadow_enabled = false
		l.light_energy = ENERGY
		l.omni_range = RANGE_M
		add_child(l)
		_lights.append(l)
	var _r: int = _age.resize(max_nodes)
	_age.fill(LIFE_S)
	cap = max_nodes


## Applies the tier's `explosion_lights`; lights past the new cap switch off at once.
func set_cap(n: int) -> void:
	cap = clampi(n, 0, _lights.size())
	for i: int in _lights.size():
		if i >= cap:
			_age[i] = LIFE_S
			_lights[i].visible = false
	_next = 0


func capacity() -> int:
	return _lights.size()


func active_count() -> int:
	var n: int = 0
	for l: OmniLight3D in _lights:
		if l.visible:
			n += 1
	return n


## Starts a flash at `pos`; false when the tier has no explosion lights.
func flash(pos: Vector3, color: Color = Color.WHITE) -> bool:
	if cap <= 0:
		return false
	var i: int = _next
	_next = (_next + 1) % cap
	var l: OmniLight3D = _lights[i]
	l.position = pos
	l.light_color = color
	l.light_energy = ENERGY
	l.visible = true
	_age[i] = 0.0
	return true


func update(delta: float) -> void:
	for i: int in _lights.size():
		if not _lights[i].visible:
			continue
		_age[i] += delta
		if _age[i] >= LIFE_S:
			_lights[i].visible = false
		else:
			_lights[i].light_energy = ENERGY * (1.0 - _age[i] / LIFE_S)
