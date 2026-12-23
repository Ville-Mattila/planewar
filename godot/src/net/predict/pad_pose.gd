class_name PadPose extends RefCounted
## The server's exact float32 position of a structure, recovered on the client from its quantised wire position without
## a wire change (NET-18 review round 1). Every structure is created by `Build.stamp` (BUILD, the start kit; Relays are
## neutral and never a pad), which places it at `centre_dir(footprint cells) * (PLANET_RADIUS + terrain.height_at(c))`,
## and structures never move. The footprint is a pure function of (anchor cell on GRID_BUILD, def footprint, rotation),
## so the client tries the anchors around the quantised position under each rotation (rotation 0 first: the start kit
## and the default BUILD) and keeps the first candidate within MATCH_M of the wire position. Distinct footprint centres
## are >= half a build cell (~4.6 m) apart and the wire error is <= 3.5 cm (04 s3.2), so the match is unique up to the
## summation order of an identical cell set (< 1 mm). No match (a cube-corner footprint walk the mirror disagrees with, a
## structure some later task places another way) returns the wire position unchanged.
##
## The walk mirrors `BuildFootprint.cells` / `centre_dir` (sim/build) line for line using only `core/sphere.gd`; net may
## not name BuildFootprint (01 s9.2), so `test/unit/net/test_pad_pose.gd` pins the mirror against it bit for bit,
## including footprints that straddle cube edges and corners.

const MATCH_M: float = 0.25                 ## accept radius around the wire position (wire error <= 3.5 cm)
const _UD: PackedInt32Array = [Sphere.DIR_POS_U, Sphere.DIR_POS_V, Sphere.DIR_NEG_U, Sphere.DIR_NEG_V]
const _VD: PackedInt32Array = [Sphere.DIR_POS_V, Sphere.DIR_NEG_U, Sphere.DIR_NEG_V, Sphere.DIR_POS_U]
const _N: int = Sphere.GRID_BUILD

var terrain: Terrain = null
var tried: int = 0                          ## candidates evaluated by the last `exact` call (perf / tests)
var _out: PackedInt32Array = PackedInt32Array()
var _crossed: bool = false
var _ud: int = 0
var _vd: int = 0


func _init(map_terrain: Terrain = null) -> void:
	terrain = map_terrain


## The exact position of a structure with footprint `w` x `h` whose wire position is `q`; `q` itself when no candidate
## footprint lands within MATCH_M.
func exact(q: Vector3, w: int, h: int) -> Vector3:
	tried = 0
	if terrain == null or w <= 0 or h <= 0 or q.length_squared() == 0.0:
		return q
	var c0: int = Sphere.cell_of(q.normalized(), _N)
	var around: PackedInt32Array = Sphere.neighbours8(c0, _N)
	for r: int in 4:
		for k: int in around.size() + 1:
			var p: Vector3 = site_point(c0 if k == 0 else around[k - 1], w, h, r)
			tried += 1
			if p.distance_to(q) < MATCH_M:
				return p
	return q


## `Build._site_point` after `BuildFootprint.cells(anchor, w, h, rotation)`.
func site_point(anchor: int, w: int, h: int, rotation: int) -> Vector3:
	var c: Vector3 = centre_dir(cells(anchor, w, h, rotation))
	return c * (Sphere.PLANET_RADIUS + terrain.height_at(c))


## `BuildFootprint.cells`: unique footprint cells in walk order; the array is reused by the next call.
func cells(anchor: int, w: int, h: int, rotation: int) -> PackedInt32Array:
	var _r: int = _out.resize(0)
	_crossed = false
	_ud = _UD[rotation & 3]
	_vd = _VD[rotation & 3]
	var c: int = _walk(anchor, false, -1, w >> 1)
	c = _walk(c, true, -1, h >> 1)
	for b: int in h:
		var ud0: int = _ud
		var vd0: int = _vd
		var x: int = c
		for a: int in w:
			if not _crossed or not _out.has(x):
				var _p: bool = _out.push_back(x)
			if a < w - 1:
				x = _walk(x, false, 1, 1)
		_ud = ud0
		_vd = vd0
		if b < h - 1:
			c = _walk(c, true, 1, 1)
	return _out


## `BuildFootprint.centre_dir`: the mean direction of `cs`, summed in walk order (float32, like the server).
static func centre_dir(cs: PackedInt32Array) -> Vector3:
	var s: Vector3 = Vector3.ZERO
	for c: int in cs:
		s += Sphere.cell_center_dir(c, _N)
	return s.normalized()


func _walk(cell: int, use_v: bool, sign_step: int, steps: int) -> int:
	var c: int = cell
	for _i: int in steps:
		var axis: int = _vd if use_v else _ud
		var d: int = (axis ^ 1) if sign_step < 0 else axis
		var nx: int = Sphere.neighbour_cell(c, _N, d)
		if Sphere.cell_face(nx, _N) != Sphere.cell_face(c, _N):
			_crossed = true
			_reframe(c, nx, d, use_v, sign_step < 0)
		c = nx
	return c


func _reframe(old: int, nx: int, d: int, use_v: bool, back: bool) -> void:
	var face: int = Sphere.cell_face(old, _N)
	var nd: int = Sphere.EDGE_NEIGHBOUR[(face * 4 + d) * Sphere.EDGE_NEIGHBOUR_STRIDE + 1] ^ 1
	var perp_old: int = _ud if use_v else _vd
	var t_old: Vector3 = Sphere.cell_center_dir(Sphere.neighbour_cell(old, _N, perp_old), _N) - Sphere.cell_center_dir(old, _N)
	var c0: int = Sphere.DIR_NEG_V if nd < Sphere.DIR_NEG_V else Sphere.DIR_NEG_U
	var here: Vector3 = Sphere.cell_center_dir(nx, _N)
	var ta: Vector3 = Sphere.cell_center_dir(Sphere.neighbour_cell(nx, _N, c0), _N) - here
	var tb: Vector3 = Sphere.cell_center_dir(Sphere.neighbour_cell(nx, _N, c0 + 1), _N) - here
	var perp_new: int = c0 if ta.dot(t_old) >= tb.dot(t_old) else c0 + 1
	var axis_new: int = (nd ^ 1) if back else nd
	if use_v:
		_vd = axis_new
		_ud = perp_new
	else:
		_ud = axis_new
		_vd = perp_new
