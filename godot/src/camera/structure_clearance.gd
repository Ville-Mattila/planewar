class_name StructureClearance extends RefCounted
## Keeps a chase camera outside structure meshes (UX-59, K24). The caller passes each drawn structure as plain data
## (base point on the ground, circumradius and roof height of its mesh). A camera over the footprint is lifted above
## the roof; around it the lift fades to nothing over `blend_ratio` x the height still missing, so it never jumps and is exactly
## zero away from structures. Lifting (rather than shortening the arm) also works for a unit inside the footprint.
## That roof rule (`lift`) is for hover, take-off, landing and ground units; in normal flight `dodge` moves the camera
## only as far as the mesh requires (sideways past a wall, or over the roof), starting early at `flight_shift_mps`.
## Pure, allocates nothing per call. Tuning: camera.json `chase.structure`.

const SPEC_DEFAULTS: Dictionary = {"clearance_m": 2.5, "blend_ratio": 1.0, "flight_shift_mps": 60.0}
const _EPS: float = 1e-3

var clearance_m: float = 0.0
var blend_ratio: float = 0.0
var flight_shift_mps: float = 0.0      ## the fastest a structure moves the camera in normal flight

var _base: PackedVector3Array = PackedVector3Array()
var _size: PackedVector2Array = PackedVector2Array()


func _init() -> void:
	configure(CameraTuning.new())


func configure(tuning: CameraTuning) -> void:
	var sec: String = "chase/structure"
	clearance_m = tuning.num(sec, "clearance_m", CameraTuning.as_num(SPEC_DEFAULTS, "clearance_m", 0.0))
	blend_ratio = tuning.num(sec, "blend_ratio", CameraTuning.as_num(SPEC_DEFAULTS, "blend_ratio", 0.0))
	flight_shift_mps = tuning.num(sec, "flight_shift_mps", CameraTuning.as_num(SPEC_DEFAULTS, "flight_shift_mps", 0.0))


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
		var reach: float = inner + maxf(top * blend_ratio, 1.0) + top + top   # cheap reject: most structures are far from the camera
		if rel.length_squared() >= reach * reach:
			continue
		var axis: Vector3 = base.normalized()
		var h: float = rel.dot(axis)
		if h >= top:
			continue
		var band: float = maxf((top - h) * blend_ratio, 1.0)   # a camera already high gets a narrower ramp
		var rho: float = (rel - axis * h).length()
		if rho >= inner + band:
			continue
		out = maxf(out, (top - h) * (1.0 - CamMath.smootherstep(clampf((rho - inner) / band, 0.0, 1.0))))
	return out


## Normal flight: the offset that takes a camera moving at `v` out of the way of the structures, as short as possible
## (sideways past the wall, or up over the roof), each reduced by what `flight_shift_mps` can still cover before the
## camera gets there. ZERO when its straight path meets none.
func dodge(cam: Vector3, v: Vector3) -> Vector3:
	var out: Vector3 = Vector3.ZERO
	for i: int in mini(_base.size(), _size.size()):
		var rel: Vector3 = cam - _base[i]
		var axis: Vector3 = _base[i].normalized()
		var inner: float = _size[i].x + clearance_m
		var top: float = _size[i].y + clearance_m
		var h: float = rel.dot(axis)
		var p: Vector3 = rel - axis * h
		var vh: float = v.dot(axis)
		var u: Vector3 = v - axis * vh
		var speed: float = u.length()
		# The whole straight path decides (not where the camera is on it), so sideways or over stays one choice per pass.
		var t_near: float = -p.dot(u) / (speed * speed) if speed > _EPS else 0.0
		var q: Vector3 = p + u * t_near
		var rho: float = q.length()
		if rho >= inner or cam.dot(axis) <= 0.0:
			continue
		var half: float = sqrt(inner * inner - rho * rho) / speed if speed > _EPS else 0.0
		if speed > _EPS and t_near + half < 0.0:
			continue   # the camera is past it
		var t_in: float = maxf(t_near - half, 0.0)
		var up: float = top - (h + vh * t_in)
		if up <= 0.0:
			continue
		var side: float = inner - rho
		var dir: Vector3 = axis
		var dist: float = up
		if side < up:
			dist = side
			dir = q / rho if rho > _EPS else axis.cross(u).normalized()
		dist -= flight_shift_mps * t_in
		if dist > out.length():
			out = dir * dist
	return out
