class_name GhostTracker extends RefCounted
## Fog ghosts (docs/06 s7.4, R0 C2-35): an enemy that leaves the interest set with ROSTER_REMOVE reason OUT_OF_VISION
## is kept as {def_id, team, pos, time} and drawn hollow, alpha `ghost_alpha_start` -> `ghost_alpha_end` over
## `ghost_fade_s`, without extrapolation. Dropped on re-sighting, DEATH or the fade end. LEFT_INTEREST makes none.

class Ghost extends RefCounted:
	var id: int = 0
	var def_id: int = -1
	var team: int = -1
	var pos: Vector3 = Vector3.ZERO
	var t0_s: float = 0.0

var local_team: int = -1
var _ghosts: Dictionary = {}   ## id -> Ghost


func _init(p_local_team: int = -1) -> void:
	local_team = p_local_team


## ROSTER_REMOVE of `id`; `reason` is `Protocol.RosterRemoveReason`. def_id / team / pos are the last known values.
func on_removed(id: int, reason: int, def_id: int, team: int, pos: Vector3, now_s: float) -> void:
	if reason != Protocol.RosterRemoveReason.OUT_OF_VISION:
		var _e: bool = _ghosts.erase(id)
		return
	if team == local_team:
		return
	var g: Ghost = Ghost.new()
	g.id = id
	g.def_id = def_id
	g.team = team
	g.pos = pos
	g.t0_s = now_s
	_ghosts[id] = g


## The entity is visible again (any roster add).
func on_sighted(id: int) -> void:
	var _e: bool = _ghosts.erase(id)


func tick(now_s: float) -> void:
	var gone: Array[int] = []
	for id: int in _ghosts:
		var g: Ghost = _ghosts[id]
		if now_s - g.t0_s >= RtsParams.param("ghost_fade_s"):
			gone.append(id)
	for id: int in gone:
		var _e: bool = _ghosts.erase(id)


func count() -> int:
	return _ghosts.size()


func has(id: int) -> bool:
	return _ghosts.has(id)


## Live ghosts, oldest first.
func list() -> Array[Ghost]:
	var out: Array[Ghost] = []
	for id: int in _ghosts:
		var g: Ghost = _ghosts[id]
		out.append(g)
	out.sort_custom(func(a: Ghost, b: Ghost) -> bool: return a.t0_s < b.t0_s)
	return out


## Linear 80 % -> 20 %; 0 once the fade is over.
static func alpha(g: Ghost, now_s: float) -> float:
	var t: float = (now_s - g.t0_s) / RtsParams.param("ghost_fade_s")
	if t >= 1.0:
		return 0.0
	return lerpf(RtsParams.param("ghost_alpha_start"), RtsParams.param("ghost_alpha_end"), clampf(t, 0.0, 1.0))
