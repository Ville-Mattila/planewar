class_name WreckEase
extends RefCounted
## Wreck release ease (R0 A-179, ART-17; presentation only): a wreck released from a tow is at its surface rest position
## in the sim on the UNTETHERED tick, so its view would pop from the towed pose. `WreckEase` remembers the last towed
## position of every wreck with a known `link`, and after `SimEvent.Kind.UNTETHERED` returns an eased position from that
## pose to the sim rest pose over `EASE_S` (smoothstep). Position only; reduced motion snaps (no ease).

const EASE_S: float = 0.6
const MAX_TRACKED: int = 64

var reduced_motion: bool = false

var _towed: Dictionary = {}    ## wreck id -> last towed world position
var _from: Dictionary = {}     ## wreck id -> towed position at release
var _start: Dictionary = {}    ## wreck id -> clock at release
var _clock: float = 0.0


## Pure ease: `t` seconds after release, from the towed pose to the rest pose.
static func eased(from: Vector3, rest: Vector3, t: float) -> Vector3:
	var k: float = clampf(t / EASE_S, 0.0, 1.0)
	return from.lerp(rest, k * k * (3.0 - 2.0 * k))


## Call once per frame with the live wreck ids: records towed positions, advances the clock.
func observe(view: SimView, wreck_ids: PackedInt32Array, delta: float) -> void:
	_clock += delta
	if _towed.size() > MAX_TRACKED:
		_towed.clear()
	for w: int in wreck_ids:
		if view.link(w) != 0:
			_towed[w] = view.pos(w)


## An UNTETHERED event for `wreck`: starts its ease from the last towed pose (none known: no ease).
func released(wreck: int) -> bool:
	if reduced_motion or not _towed.has(wreck):
		return false
	_from[wreck] = _towed[wreck]
	_start[wreck] = _clock
	var _e: bool = _towed.erase(wreck)
	return true


func easing(wreck: int) -> bool:
	return _from.has(wreck)


## Position to draw for `wreck` whose sim rest position is `rest`.
func position_for(wreck: int, rest: Vector3) -> Vector3:
	if not _from.has(wreck):
		return rest
	var t0: float = _start[wreck]
	var t: float = _clock - t0
	if t >= EASE_S:
		var _a: bool = _from.erase(wreck)
		var _b: bool = _start.erase(wreck)
		return rest
	var f: Vector3 = _from[wreck]
	return eased(f, rest, t)
