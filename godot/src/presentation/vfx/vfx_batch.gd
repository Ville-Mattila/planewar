class_name VfxBatch
extends MultiMeshPool
## One batched draw of `VfxPool` (07 s5.3, ART-43): a MultiMesh of one `VfxCatalog.Shape` whose live instances sit
## densely in `buffer` (12 transform floats, 4 colour, 4 custom per instance). Adding appends, removing moves the last
## instance into the hole, so `visible_instance_count` is always the live count. `upload` pushes the buffer to the
## MultiMesh in one call and only when something changed, so a live effect costs no per-frame write. The buffer is kept
## on the CPU (the server copy is write-only on the dummy renderer), which is also what tests read back.

const SHADER: String = "res://src/presentation/shaders/vfx_batch.gdshader"
const STRIDE: int = 20   ## floats per instance
const COLOR_AT: int = 12
const CUSTOM_AT: int = 16

var buffer: PackedFloat32Array = PackedFloat32Array()
var slots: PackedInt32Array = PackedInt32Array()   ## dense index -> owning pool slot
var dirty: bool = false


## One additive batch material shared by every shape (a single shader variant to pre-warm).
static func make_material() -> ShaderMaterial:
	MoonLight.ensure_globals()
	var m: ShaderMaterial = ShaderMaterial.new()
	m.shader = load(SHADER)
	return m


func setup_batch(mesh: Mesh, material: Material, p_capacity: int) -> void:
	setup(mesh, material, p_capacity, true)
	var _r1: int = buffer.resize(p_capacity * STRIDE)
	var _r2: int = slots.resize(p_capacity)
	buffer.fill(0.0)
	slots.fill(-1)
	multimesh.buffer = buffer


## Appends an instance for pool slot `slot`; returns its dense index (the caller guarantees room).
func add(slot: int, xf: Transform3D, color: Color, custom: Color) -> int:
	var i: int = count
	var o: int = i * STRIDE
	var b: Basis = xf.basis
	var org: Vector3 = xf.origin
	buffer[o] = b.x.x
	buffer[o + 1] = b.y.x
	buffer[o + 2] = b.z.x
	buffer[o + 3] = org.x
	buffer[o + 4] = b.x.y
	buffer[o + 5] = b.y.y
	buffer[o + 6] = b.z.y
	buffer[o + 7] = org.y
	buffer[o + 8] = b.x.z
	buffer[o + 9] = b.y.z
	buffer[o + 10] = b.z.z
	buffer[o + 11] = org.z
	buffer[o + COLOR_AT] = color.r
	buffer[o + COLOR_AT + 1] = color.g
	buffer[o + COLOR_AT + 2] = color.b
	buffer[o + COLOR_AT + 3] = color.a
	buffer[o + CUSTOM_AT] = custom.r
	buffer[o + CUSTOM_AT + 1] = custom.g
	buffer[o + CUSTOM_AT + 2] = custom.b
	buffer[o + CUSTOM_AT + 3] = custom.a
	slots[i] = slot
	count += 1
	dirty = true
	return i


## Removes dense instance `i` by moving the last one into its place; returns the pool slot that moved (-1 when none).
func remove(i: int) -> int:
	var last: int = count - 1
	var moved: int = -1
	if i != last:
		var src: int = last * STRIDE
		var dst: int = i * STRIDE
		for k: int in STRIDE:
			buffer[dst + k] = buffer[src + k]
		moved = slots[last]
		slots[i] = moved
	slots[last] = -1
	count = last
	dirty = true
	return moved


## Pushes the buffer and the live count to the MultiMesh (one call, only when changed).
func upload() -> void:
	if not dirty:
		return
	dirty = false
	multimesh.buffer = buffer
	multimesh.visible_instance_count = count


## Shifts every live birth time back by `offset` seconds (the pool rebases its clock to keep float precision).
func rebase(offset: float) -> void:
	for i: int in count:
		buffer[i * STRIDE + CUSTOM_AT] -= offset
	dirty = true


func clear() -> void:
	count = 0
	slots.fill(-1)
	dirty = true
	upload()


## Custom data (birth_s, life_s, mode, intensity) of dense instance `i` (tests, recounts).
func custom_of(i: int) -> Color:
	var o: int = i * STRIDE + CUSTOM_AT
	return Color(buffer[o], buffer[o + 1], buffer[o + 2], buffer[o + 3])


func color_of(i: int) -> Color:
	var o: int = i * STRIDE + COLOR_AT
	return Color(buffer[o], buffer[o + 1], buffer[o + 2], buffer[o + 3])


func transform_of(i: int) -> Transform3D:
	var o: int = i * STRIDE
	var b: Basis = Basis(
		Vector3(buffer[o], buffer[o + 4], buffer[o + 8]),
		Vector3(buffer[o + 1], buffer[o + 5], buffer[o + 9]),
		Vector3(buffer[o + 2], buffer[o + 6], buffer[o + 10]))
	return Transform3D(b, Vector3(buffer[o + 3], buffer[o + 7], buffer[o + 11]))
