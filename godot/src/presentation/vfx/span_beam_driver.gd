class_name SpanBeamDriver
extends RefCounted
## Feeds `SpanBeamPool` from a `SimView` (07 s6, ART-17). Dock beams: every DOCKED ship (`dock_state` 2) with a pad
## (`link`) that still has service to do (`service_progress` fuel / ammo / repair below 1) gets a beam from the pad to
## its tail in the tone of the first unfinished service. Tethers: every wreck with a known `link` (the towing Hauler;
## 0 = unknown, `NetSimView` until NET-63) gets a cylinder from the Hauler to the wreck, its wreck end swayed by
## `TetherSway`. Within `RANGE_M` of the camera only.

const RANGE_M: float = 800.0
const DOCK_WIDTH_M: float = 3.0
const TETHER_WIDTH_M: float = 0.8
const DOCKED: int = 2
const MAX_TRACKED: int = 64

var beams: SpanBeamPool = null
var sway: TetherSway = TetherSway.new()

var _prev_fwd: Dictionary = {}   ## hauler id -> Vector3 forward at the last frame


func _init(p_beams: SpanBeamPool = null) -> void:
	beams = p_beams


static func dock_tone(progress: Vector3) -> int:
	if progress.x < 1.0:
		return SpanBeamPool.Tone.FUEL
	if progress.y < 1.0:
		return SpanBeamPool.Tone.AMMO
	if progress.z < 1.0:
		return SpanBeamPool.Tone.REPAIR
	return -1


## Rebuilds the spans of one frame from `ship_ids` (docked ships) and `wreck_ids`; returns spans drawn.
func observe(view: SimView, ship_ids: PackedInt32Array, wreck_ids: PackedInt32Array, cam_pos: Vector3, delta: float) -> int:
	if beams == null:
		return 0
	beams.begin()
	var r2: float = RANGE_M * RANGE_M
	for id: int in ship_ids:
		if view.dock_state(id) != DOCKED:
			continue
		var pad: int = view.link(id)
		var p: Vector3 = view.pos(id)
		var tone: int = dock_tone(view.service_progress(id))
		if pad == 0 or tone < 0 or p.distance_squared_to(cam_pos) > r2:
			continue
		var _a: bool = beams.add(view.pos(pad), p, DOCK_WIDTH_M, tone)
	var live: PackedInt32Array = PackedInt32Array()
	for w: int in wreck_ids:
		var hauler: int = view.link(w)
		if hauler == 0 or not view.alive(hauler):
			continue
		var wp: Vector3 = view.pos(w)
		if wp.distance_squared_to(cam_pos) > r2:
			continue
		var b: Basis = view.basis(hauler)
		var off: float = sway.step(w, _yaw_rate(hauler, b, delta), delta)
		var _t: bool = beams.add(view.pos(hauler), wp + b.x * off, TETHER_WIDTH_M, SpanBeamPool.Tone.TETHER)
		var _l: bool = live.push_back(w)
	sway.prune(live)
	beams.commit()
	return beams.count


## Signed yaw rate (rad/s, + = right) of the Hauler from its forward vector change about its up axis.
func _yaw_rate(hauler: int, b: Basis, delta: float) -> float:
	if _prev_fwd.size() > MAX_TRACKED:
		_prev_fwd.clear()
	var fwd: Vector3 = -b.z
	var prev: Vector3 = _prev_fwd.get(hauler, fwd)
	_prev_fwd[hauler] = fwd
	if delta <= 0.0:
		return 0.0
	return prev.signed_angle_to(fwd, -b.y) / delta
