class_name PathGrid extends RefCounted
## The 6 x 256^2 path grid of ADR-05 / 03 s3.6: per-cell weights (baked `face<f>.path.u8`, 1..254 cost, 0 and 255
## impassable), the per-cell maximum slope (baked `face<f>.pslope.u8`, TA-54; lazy from `Terrain.slope_deg_at` over
## the covered texels when the map has none, e.g. test fixtures), per-face
## change counters, cell centre directions and the non-allocating 8-neighbour enumeration with the cube-edge table
## of `Sphere.neighbour_cell` (7 neighbours at the 24 cube-corner cells). Lane-internal to `Pathing`.

const N: int = Sphere.GRID_PATH
const SHIFT: int = 8                       ## log2(N); _init asserts 1 << SHIFT == N
const LOW: int = N - 1                     ## bit mask of i and j
const FACES: int = 6
const CELLS: int = FACES * N * N
const W_BLOCKED: int = 255                 ## baker value for impassable (03 s8.2 step 7)
const W_ZERO: int = 0                      ## 03 s3.2 table value for impassable; both block
const SLOPE_UNKNOWN: int = 255             ## slope_q sentinel: not yet sampled
const SLOPE_NO_LIMIT: int = 254            ## limit_q of mask 0: only weights block
const _SLOPE_Q_PER_DEG: int = 2            ## slope_q steps per degree (Terrain.SLOPE_STEP_DEG = 0.5)

var weights: PackedByteArray = PackedByteArray()      ## CELLS bytes, cell id = (face * N + j) * N + i
var slope_q: PackedByteArray = PackedByteArray()      ## CELLS bytes, max slope in 0.5 degree steps or SLOPE_UNKNOWN
var face_version: PackedInt32Array = PackedInt32Array()   ## bumped by every set_weight on that face (C1-05)
var nb: PackedInt32Array = PackedInt32Array()         ## neighbours() output: 0 -u, 1 +u, 2 -v, 3 +v, 4..7 diagonals or -1
var terrain: Terrain = null
var baked_slope_hash: String = ""          ## map_hash of the bake whose pslope bytes fill slope_q ("" = lazy sampling)
var weights_custom: bool = false           ## weights changed since load_weights (set_weight, set_weights): S4 writes them
var slopes_custom: bool = false            ## override_slope used since the last set_terrain / set_weights: S4 writes slope_q
var _tan: PackedFloat64Array = PackedFloat64Array()
var _fn: PackedVector3Array = PackedVector3Array()
var _fs: PackedVector3Array = PackedVector3Array()
var _ft: PackedVector3Array = PackedVector3Array()
var _w_rev: int = 0                        ## bumped by every weight change; keys the compressed S4 block
var _w_blob: PackedByteArray = PackedByteArray()
var _w_blob_rev: int = -1


func _init() -> void:
	assert((1 << SHIFT) == N, "PathGrid: GRID_PATH must be 2^SHIFT")
	var _r: int = weights.resize(CELLS)
	weights.fill(1)
	_r = slope_q.resize(CELLS)
	slope_q.fill(SLOPE_UNKNOWN)
	_r = face_version.resize(FACES)
	_r = nb.resize(8)
	_r = _tan.resize(N)
	for i: int in N:
		_tan[i] = tan((float(i + i + 1) / float(N) - 1.0) * PI * 0.5 * 0.5)
	for f: int in FACES:
		var b: Basis = Sphere.face_frame(f)
		var _a: bool = _fs.push_back(b.x)
		_a = _ft.push_back(b.y)
		_a = _fn.push_back(b.z)


## Installs CELLS weight bytes (the six `path.u8` faces concatenated); false and unchanged on a size mismatch.
func set_weights(bytes: PackedByteArray) -> bool:
	if bytes.size() != CELLS:
		return false
	weights = bytes.duplicate()
	slope_q.fill(SLOPE_UNKNOWN)
	baked_slope_hash = ""
	weights_custom = true
	slopes_custom = false
	_w_rev += 1
	return true


## The six `face<f>.path.u8` files of `map_dir` concatenated, each SHA-256 checked against meta.json; empty on any
## missing file, size or hash mismatch (a corrupt map on one peer would desync routes).
static func read_faces(map_dir: String) -> PackedByteArray:
	return _read_kind(map_dir, "path")


## (TA-54) The six baked `face<f>.pslope.u8` files, checked like read_faces; empty when absent or corrupt.
static func read_slope_faces(map_dir: String) -> PackedByteArray:
	return _read_kind(map_dir, "pslope")


static func _read_kind(map_dir: String, kind: String) -> PackedByteArray:
	var all: PackedByteArray = PackedByteArray()
	var outputs: Dictionary = meta_outputs(map_dir)
	for f: int in FACES:
		var file: String = "face%d.%s.u8" % [f, kind]
		var bytes: PackedByteArray = FileAccess.get_file_as_bytes(map_dir.path_join(file))
		var ctx: HashingContext = HashingContext.new()
		var _s: Error = ctx.start(HashingContext.HASH_SHA256)
		_s = ctx.update(bytes)
		if bytes.size() != N * N or ctx.finish().hex_encode() != str(outputs.get(file, "")):
			return PackedByteArray()
		all.append_array(bytes)
	return all


## meta.json's `outputs` (file -> SHA-256) of `map_dir`; empty when unreadable.
static func meta_outputs(map_dir: String) -> Dictionary:
	var meta: Variant = JSON.parse_string(FileAccess.get_file_as_string(map_dir.path_join("meta.json")))
	if not (meta is Dictionary):
		return {}
	var m: Dictionary = meta
	return m.get("outputs", {})


## Installs the baked per-path-cell max slope (CELLS bytes of `read_faces(dir, "pslope")`, 0.5 degree steps) of the
## map whose meta.json says `map_hash`; `set_terrain` keeps it while that map's Terrain is the slope source.
func install_baked_slopes(bytes: PackedByteArray, map_hash: String) -> bool:
	if bytes.size() != CELLS:
		return false
	slope_q = bytes.duplicate()
	slopes_custom = false
	baked_slope_hash = map_hash
	return true


## Slope source; drops every memoised slope unless they are the baked ones of this very map (same map_hash) and no
## slope was overridden since.
func set_terrain(t: Terrain) -> void:
	terrain = t
	if baked_slope_hash != "" and not slopes_custom and t != null and t.map_hash == baked_slope_hash:
		return
	slope_q.fill(SLOPE_UNKNOWN)
	slopes_custom = false
	baked_slope_hash = ""


## Neighbour `k` of `cell` in `neighbours` order (0-3 orthogonal), -1 when missing at a cube corner.
func neighbour_cell(cell: int, k: int) -> int:
	neighbours(cell)
	return nb[k]


func version_of(face: int) -> int:
	return face_version[face]


## Unit centre direction of `cell` (equal-angle; equals Sphere.cell_center_dir(cell, N) to float rounding).
func center_dir(cell: int) -> Vector3:
	var f: int = cell >> (SHIFT + SHIFT)
	return (_fn[f] + _fs[f] * _tan[cell & LOW] + _ft[f] * _tan[(cell >> SHIFT) & LOW]).normalized()


## Cell of the direction of `p` (any non-zero vector).
static func cell_of(p: Vector3) -> int:
	return Sphere.cell_of(p, N)


## Coarse cluster (16 x 16 cells, Sphere grid n = N >> 4) containing `cell`.
static func cluster_of(cell: int) -> int:
	var f: int = cell >> (SHIFT + SHIFT)
	return (((f << 4) + ((cell >> (SHIFT + 4)) & 15)) << 4) + ((cell & LOW) >> 4)


## True when `cell` can be entered under slope limit `limit_q` (0.5 degree steps; SLOPE_NO_LIMIT = weights only).
func passable(cell: int, limit_q: int) -> bool:
	var w: int = weights[cell]
	if w == W_BLOCKED or w == W_ZERO:
		return false
	if limit_q >= SLOPE_NO_LIMIT:
		return true
	var s: int = slope_q[cell]
	if s == SLOPE_UNKNOWN:
		s = sample_slope(cell)
	return s <= limit_q


## Fills `nb` with the 8 neighbours of `cell` (-1 for the missing diagonal at a cube corner), same set and
## construction as Sphere.neighbours8 but without allocating. Interior cells take the integer fast path.
func neighbours(cell: int) -> void:
	var i: int = cell & LOW
	var j: int = (cell >> SHIFT) & LOW
	if i > 0 and i < LOW and j > 0 and j < LOW:
		nb[0] = cell - 1
		nb[1] = cell + 1
		nb[2] = cell - N
		nb[3] = cell + N
		nb[4] = cell - N - 1
		nb[5] = cell - N + 1
		nb[6] = cell + N - 1
		nb[7] = cell + N + 1
		return
	for d: int in 4:
		nb[d] = Sphere.neighbour_cell(cell, N, d)
	for k: int in 4:
		var du: int = k & 1
		var dv: int = Sphere.DIR_NEG_V + (k >> 1)
		var i_in: bool = i > 0 if du == Sphere.DIR_NEG_U else i < LOW
		var j_in: bool = j > 0 if dv == Sphere.DIR_NEG_V else j < LOW
		if i_in:
			nb[4 + k] = Sphere.neighbour_cell(nb[du], N, dv)
		elif j_in:
			nb[4 + k] = Sphere.neighbour_cell(nb[dv], N, du)
		else:
			nb[4 + k] = -1


## Maximum baked slope (0.5 degree steps) over the terrain texels covering `cell`; memoised in slope_q. Flat stub
## or no terrain: 0. Texel x of a face of n texels sits at u = x / (n - 1) (Terrain), cell i spans [i, i+1] / N.
func sample_slope(cell: int) -> int:
	var q: int = 0
	if terrain != null and terrain.is_loaded():
		var n: int = terrain.face_resolution
		var f: int = cell >> (SHIFT + SHIFT)
		var x0: int = (cell & LOW) * (n - 1) >> SHIFT
		var y0: int = ((cell >> SHIFT) & LOW) * (n - 1) >> SHIFT
		var x1: int = mini(n - 1, (((cell & LOW) + 1) * (n - 1) + LOW) >> SHIFT)
		var y1: int = mini(n - 1, ((((cell >> SHIFT) & LOW) + 1) * (n - 1) + LOW) >> SHIFT)
		for y: int in range(y0, y1 + 1):
			var row: int = (f * n + y) * n
			for x: int in range(x0, x1 + 1):
				q = maxi(q, int(terrain.slope_deg_at(row + x) * float(_SLOPE_Q_PER_DEG)))
	q = mini(q, SLOPE_NO_LIMIT - 1)
	slope_q[cell] = q
	return q


## Fixes the memoised slope of `cell` (test fixtures; Build flattening once TA-19 needs it). Pathing.override_slope
## also drops the region graphs and the cache.
func override_slope(cell: int, slope_deg: int) -> void:
	slope_q[cell] = mini(slope_deg * _SLOPE_Q_PER_DEG, SLOPE_NO_LIMIT - 1)
	slopes_custom = true
	baked_slope_hash = ""


## Slope limit in slope_q units for a request mask (bits 0-7 = max slope in whole degrees; 0 = no limit).
static func limit_q_of(mask: int) -> int:
	var deg: int = mask & 0xFF
	return SLOPE_NO_LIMIT if deg == 0 else deg * _SLOPE_Q_PER_DEG


## Sets one weight and bumps the face counter. Returns true when passability (ignoring slope) flipped.
func set_weight(cell: int, w: int) -> bool:
	var old: int = weights[cell]
	var nw: int = clampi(w, W_ZERO, W_BLOCKED)
	weights[cell] = nw
	weights_custom = true
	_w_rev += 1
	var f: int = cell >> (SHIFT + SHIFT)
	face_version[f] += 1
	return blocks(old) != blocks(nw)


static func blocks(w: int) -> bool:
	return w == W_BLOCKED or w == W_ZERO


## Sum of face_version over the faces in `face_bits` (bit f = face f). Counters only grow, so equal sums for the
## same face set mean no face in the set changed.
func version_sum(face_bits: int) -> int:
	var s: int = 0
	for f: int in FACES:
		if ((face_bits >> f) & 1) != 0:
			s += face_version[f]
	return s


## S4 (TA-50): face counters, then the weights only when they differ from the loaded map and slope_q only when a
## slope was overridden (the lazy slope memo is a pure function of the terrain), each zstd-compressed.
func write_state(buf: StreamPeerBuffer) -> void:
	buf.put_var(face_version)
	buf.put_var(weights_custom)
	if weights_custom:
		if _w_blob_rev != _w_rev:
			_w_blob = weights.compress(FileAccess.COMPRESSION_ZSTD)
			_w_blob_rev = _w_rev
		buf.put_var(_w_blob)
	buf.put_var(slopes_custom)
	if slopes_custom:
		put_z(buf, slope_q)


## Reads write_state's bytes over a grid holding the same map's weights and terrain; false on malformed bytes.
func read_state(buf: StreamPeerBuffer) -> bool:
	var fv: Variant = buf.get_var()
	var wc: Variant = buf.get_var()
	if typeof(fv) != TYPE_PACKED_INT32_ARRAY or typeof(wc) != TYPE_BOOL:
		return false
	var fva: PackedInt32Array = fv
	if fva.size() != FACES:
		return false
	face_version = fva
	weights_custom = wc
	if weights_custom:
		var w: PackedByteArray = get_z(buf, CELLS)
		if w.is_empty():
			return false
		weights = w
		_w_rev += 1
	var sc: Variant = buf.get_var()
	if typeof(sc) != TYPE_BOOL:
		return false
	slopes_custom = sc
	if slopes_custom:
		var s: PackedByteArray = get_z(buf, CELLS)
		if s.is_empty():
			return false
		slope_q = s
		baked_slope_hash = ""
	return true


## S4 helpers: one zstd-compressed byte block (put_z) and its inverse to exactly `size` bytes (get_z; empty on error).
static func put_z(buf: StreamPeerBuffer, bytes: PackedByteArray) -> void:
	buf.put_var(bytes.compress(FileAccess.COMPRESSION_ZSTD))


static func get_z(buf: StreamPeerBuffer, size: int) -> PackedByteArray:
	if buf.get_available_bytes() <= 0:
		return PackedByteArray()
	var v: Variant = buf.get_var()
	if typeof(v) != TYPE_PACKED_BYTE_ARRAY:
		return PackedByteArray()
	var z: PackedByteArray = v
	var out: PackedByteArray = z.decompress(size, FileAccess.COMPRESSION_ZSTD)
	return out if out.size() == size else PackedByteArray()
