class_name NetGround extends RefCounted
## NET-67: where a straight shot meets the ground, with Collision._ground's results (end-of-tick positions, terrain
## height plus projectile radius) at a fraction of its samples. A segment of ticks is skipped when its lowest point is
## above the highest texel under it: the ends are on one cube face, a great-circle arc stays on it and runs
## monotonically in u and v, so the texel rectangle of the two ends covers every sample between them. Otherwise each
## tick of the segment is sampled exactly. The block maxima are read once from Terrain (height_texel) and kept.

const BLOCK: int = 8                ## texels per cached block edge
const SEGMENT_M: float = 140.0      ## length of a segment tried as a whole; longer ones while they stay clear
const LONGEST: int = 4              ## of SEGMENT_M
const MARGIN_M: float = 0.05        ## float slack of the segment test (towards sampling)
const MARGIN_TX: float = 0.01

var samples: int = 0                ## exact height_at samples taken (diagnostics)
var _terrain: Terrain = null
var _max: PackedInt32Array = PackedInt32Array()     ## highest u16 height per block, -1 = not read yet
var _blocks: int = 0                                ## blocks per face edge


## Advances live shot `i` of `t` to tick `to` (it may prove ticks beyond it): ends it at the first tick under ground.
## `pr` is its projectile's radius, `dt` the tick in seconds.
func advance(terrain: Terrain, t: ShotTracker, i: int, to: int, pr: float, dt: float) -> void:
	if terrain != _terrain:
		_bind(terrain)
	var at: int = t.tested[i]
	if at >= to:
		return
	var born: int = t.spawn_tick[i]
	var o: Vector3 = t.origin[i]
	var v: Vector3 = t.velocity[i]
	var last: int = t.end_tick[i]
	var span: int = maxi(int(SEGMENT_M / maxf(v.length() * dt, 0.001)), 1)
	while at < to:
		if at >= t.sampled_to[i]:
			var n: int = clampi(at - born, span, span * LONGEST) if at > born else 1 + t.seed_byte[i] % span   # staggered
			var from: Vector3 = o + v * (float(at + 1 - born) * dt)
			var b: int = mini(at + n, last)
			var clear: bool = _clear(from, o + v * (float(b - born) * dt), pr)
			if not clear and b > at + span:                                       # too long a try: one segment
				b = at + span
				clear = _clear(from, o + v * (float(b - born) * dt), pr)
			if clear:
				at = b
				continue
			t.sampled_to[i] = b
		at += 1
		if _under(o + v * (float(at - born) * dt), pr):
			t.end_at(i, at)
			break
	t.tested[i] = maxi(t.tested[i], at)


## Collision._ground's test of one position.
func _under(p: Vector3, pr: float) -> bool:
	var d: float = p.length()
	if d > Sphere.PLANET_RADIUS + Sphere.RELIEF_MAX + pr:
		return false
	samples += 1
	var h: float = _terrain.height_at(p) if _terrain != null else 0.0
	return d - Sphere.PLANET_RADIUS < h + pr


## True when no point of the straight segment a..b can be under the ground.
func _clear(a: Vector3, b: Vector3, pr: float) -> bool:
	var ab: Vector3 = b - a
	var len2: float = ab.length_squared()
	var s: float = clampf(-a.dot(ab) / len2, 0.0, 1.0) if len2 > 0.0 else 0.0
	var alt: float = (a + ab * s).length() - Sphere.PLANET_RADIUS - pr - MARGIN_M
	if alt > Sphere.RELIEF_MAX:
		return true
	if _blocks == 0:                                            # no map: the datum
		return alt > 0.0
	var fa: Vector3 = Sphere.dir_to_face_uv(a)
	var fb: Vector3 = Sphere.dir_to_face_uv(b)
	if fa.x != fb.x:
		return false
	var face: int = int(fa.x)
	var nm1: float = float(_terrain.face_resolution - 1)
	var top: int = _terrain.face_resolution - 2
	var x0: int = clampi(int(minf(fa.y, fb.y) * nm1 - MARGIN_TX), 0, top)
	var x1: int = clampi(int(maxf(fa.y, fb.y) * nm1 + MARGIN_TX), 0, top)
	var y0: int = clampi(int(minf(fa.z, fb.z) * nm1 - MARGIN_TX), 0, top)
	var y1: int = clampi(int(maxf(fa.z, fb.z) * nm1 + MARGIN_TX), 0, top)
	var need: float = (alt - Sphere.RELIEF_MIN) * float(Terrain.U16_MAX) / (Sphere.RELIEF_MAX - Sphere.RELIEF_MIN)
	for by: int in range(floori(float(y0) / BLOCK), floori(float(y1) / BLOCK) + 1):
		for bx: int in range(floori(float(x0) / BLOCK), floori(float(x1) / BLOCK) + 1):
			var k: int = (face * _blocks + by) * _blocks + bx
			var m: int = _max[k]
			if m < 0:
				m = _read_block(face, bx, by)
				_max[k] = m
			if float(m) >= need:
				return false
	return true


## Highest texel of block (bx, by), its shared far edge included: a sample in the block reads no other texel.
func _read_block(face: int, bx: int, by: int) -> int:
	var last: int = _terrain.face_resolution - 1
	var m: int = 0
	for y: int in range(by * BLOCK, mini((by + 1) * BLOCK, last) + 1):
		for x: int in range(bx * BLOCK, mini((bx + 1) * BLOCK, last) + 1):
			m = maxi(m, _terrain.height_texel(face, x, y))
	return m


func _bind(terrain: Terrain) -> void:
	_terrain = terrain
	var n: int = terrain.face_resolution if terrain != null else 0
	_blocks = ceili(float(n - 1) / float(BLOCK)) if n > 1 else 0
	var _r: int = _max.resize(Terrain.FACE_COUNT * _blocks * _blocks)
	_max.fill(-1)
