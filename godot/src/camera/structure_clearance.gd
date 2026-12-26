class_name StructureClearance extends RefCounted
## Keeps a chase camera outside structure meshes (UX-59, K24). The caller passes each drawn structure as plain data
## (base point on the ground, circumradius and roof height of its mesh). A camera over the footprint is lifted above
## the roof; around it the lift fades to nothing over `blend_ratio` x roof height, so it never jumps and is exactly
## zero away from structures. Lifting (rather than shortening the arm) also works for a unit inside the footprint.
## Pure, allocates nothing per call. Tuning: camera.json `chase.structure`.

const SPEC_DEFAULTS: Dictionary = {"clearance_m": 2.5, "blend_ratio": 1.0, "aim_full_lift_m": 10.0}

var clearance_m: float = 0.0
var blend_ratio: float = 0.0
var aim_full_lift_m: float = 0.0       ## from this lift on the camera looks straight at the followed unit

var _base: PackedVector3Array = PackedVector3Array()
var _size: PackedVector2Array = PackedVector2Array()


func _init() -> void:
	configure(CameraTuning.new())


func configure(tuning: CameraTuning) -> void:
	var sec: String = "chase/structure"
	clearance_m = tuning.num(sec, "clearance_m", CameraTuning.as_num(SPEC_DEFAULTS, "clearance_m", 0.0))
	blend_ratio = tuning.num(sec, "blend_ratio", CameraTuning.as_num(SPEC_DEFAULTS, "blend_ratio", 0.0))
	aim_full_lift_m = tuning.num(sec, "aim_full_lift_m", CameraTuning.as_num(SPEC_DEFAULTS, "aim_full_lift_m", 0.0))


## `base[i]` = the mesh origin in world space, `size[i]` = (circumradius m, roof height above the origin m).
func set_structures(base: PackedVector3Array, size: PackedVector2Array) -> void:
	_base = base
	_size = size


## Metres `cam` has to move out along its radial to clear every structure; 0 away from all of them.
func lift(cam: Vector3) -> float:
	var out: float = 0.0
	for i: int in mini(_base.size(), _size.size()):
		var base: Vector3 = _base[i]
		var rel: Vector3 = cam - base
		var top: float = _size[i].y + clearance_m
		var inner: float = _size[i].x + clearance_m
		var band: float = maxf(top * blend_ratio, 1.0)
		var reach: float = inner + band + top + top   # cheap reject: most structures are far from the camera
		if rel.length_squared() >= reach * reach:
			continue
		var axis: Vector3 = base.normalized()
		var h: float = rel.dot(axis)
		if h >= top:
			continue
		var rho: float = (rel - axis * h).length()
		if rho >= inner + band:
			continue
		out = maxf(out, (top - h) * (1.0 - CamMath.smootherstep(clampf((rho - inner) / band, 0.0, 1.0))))
	return out
