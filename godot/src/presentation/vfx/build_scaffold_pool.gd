class_name BuildScaffoldPool
extends MultiMeshPool
## `vfx_build_scaffold` (07 s6, ART-17): a hologram cage over the unbuilt part of a structure under construction.
## The clip plane rises with `build_progress` (the view's hp01 of a F_BUILDING entity, as `EntityViewPool` reads it):
## the cage box spans from the plane (progress x height) to the top of the structure, so it shrinks as the structure
## completes and vanishes at 1. One MultiMesh draw, at most `CAPACITY` (60) cages, additive, camera range `RANGE_M`.

const CAPACITY: int = 60
const FLAG_BUILDING: int = 16
const RANGE_M: float = 1500.0
const TINT: Color = Color(0.36, 0.78, 1.0, 0.8)

var drawn: int = 0


func setup_scaffold(p_capacity: int = CAPACITY) -> void:
	var m: ShaderMaterial = PoolMaterials.make_additive()
	m.set_shader_parameter(&"tint", Color(TINT.r, TINT.g, TINT.b))
	m.set_shader_parameter(&"intensity", VfxCatalog.intensity(&"vfx_build_scaffold"))
	setup(PlaceholderMeshes.crossed_quads(), m, p_capacity)


## Transform of the cage for a structure of bounding `radius` at `pos` with orientation `b` at `progress` 0..1.
static func cage_transform(pos: Vector3, b: Basis, radius: float, progress: float) -> Transform3D:
	var p: float = clampf(progress, 0.0, 1.0)
	var height: float = radius * 2.0
	var h: float = height * (1.0 - p)
	var centre: Vector3 = pos + b.y * (-radius + height * p + h * 0.5)
	return Transform3D(b.scaled_local(Vector3(radius * 2.0, h, radius * 2.0)), centre)


## Rebuilds the cages of one frame; returns how many were drawn.
func observe(view: SimView, ids: PackedInt32Array, cam_pos: Vector3) -> int:
	begin()
	var r2: float = RANGE_M * RANGE_M
	for id: int in ids:
		if (view.flags(id) & FLAG_BUILDING) == 0:
			continue
		var p: Vector3 = view.pos(id)
		var prog: float = view.hp01(id)
		if prog >= 1.0 or p.distance_squared_to(cam_pos) > r2:
			continue
		var _ok: bool = push(cage_transform(p, view.basis(id), maxf(view.radius(id), 1.0), prog), TINT)
	commit()
	drawn = count
	return drawn
