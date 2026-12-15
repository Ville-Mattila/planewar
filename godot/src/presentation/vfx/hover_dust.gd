class_name HoverDust
extends RefCounted
## Landing and hover dust (07 s6 `vfx_dust_plume`, ART-17): any ship hovering below `HOVER_ALT_M` (15 m) above the
## ground (or a pad: a LANDING_ASSIST or LAUNCHING dock state, whose pad is the surface) kicks up a radial dust ring.
## Altitude = distance from the planet centre minus `Sphere.PLANET_RADIUS` minus `SimView.terrain_height`. Docked and
## parked ships (dock_state DOCKED) and ships climbing or diving fast (> `MAX_VSPEED_MPS`) do not. One plume per ship
## per `PERIOD_S`; within `RANGE_M` of the camera. The effect id is `vfx_dust_plume` (cap 20, 8 quads).

const PLUME_ID: StringName = &"vfx_dust_plume"
const HOVER_ALT_M: float = 15.0
const MAX_VSPEED_MPS: float = 25.0
const PERIOD_S: float = 0.4
const RANGE_M: float = 800.0
const LANDING_ASSIST: int = 1
const DOCKED: int = 2
const LAUNCHING: int = 3
const MAX_TRACKED: int = 128

var pool: VfxPool = null
var raised: int = 0

var _last: Dictionary = {}   ## ship id -> clock of its last plume
var _clock: float = 0.0


func _init(p_pool: VfxPool = null) -> void:
	pool = p_pool


## Altitude of `p` above the ground (metres, may be negative).
static func altitude(view: SimView, p: Vector3) -> float:
	var r: float = p.length()
	if r <= 0.0:
		return INF
	return r - Sphere.PLANET_RADIUS - view.terrain_height(p / r)


## True when a ship at `alt_m` with `dock_state` and vertical speed `vspeed` should raise a plume.
static func wants_plume(alt_m: float, dock_state: int, vspeed: float) -> bool:
	if dock_state == DOCKED or absf(vspeed) > MAX_VSPEED_MPS:
		return false
	return alt_m < HOVER_ALT_M or dock_state == LANDING_ASSIST or dock_state == LAUNCHING


## Raises plumes for the ships in `ids`; returns how many spawned this call.
func observe(view: SimView, ids: PackedInt32Array, cam_pos: Vector3, delta: float) -> int:
	if pool == null:
		return 0
	_clock += delta
	var n: int = 0
	var r2: float = RANGE_M * RANGE_M
	for id: int in ids:
		var p: Vector3 = view.pos(id)
		if p.distance_squared_to(cam_pos) > r2 or not view.alive(id):
			continue
		var up: Vector3 = p.normalized()
		var alt: float = altitude(view, p)
		if not wants_plume(alt, view.dock_state(id), view.vel(id).dot(up)):
			continue
		var last: float = _last.get(id, -PERIOD_S)
		if _clock - last < PERIOD_S:
			continue
		if _last.size() >= MAX_TRACKED and not _last.has(id):
			var _e: bool = _last.erase(_stalest())
		_last[id] = _clock
		var ground: Vector3 = p - up * maxf(alt, 0.0)
		if pool.spawn(PLUME_ID, ground, 1.0, up):
			n += 1
	raised += n
	return n


## Ship id whose last plume is oldest (evicted at `MAX_TRACKED`, so one stale ship goes, not the whole table).
func _stalest() -> int:
	var best: int = 0
	var best_t: float = INF
	for k: int in _last:
		var t: float = _last[k]
		if t < best_t:
			best_t = t
			best = k
	return best
