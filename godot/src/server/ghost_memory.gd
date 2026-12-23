class_name GhostMemory extends RefCounted
## Last-known contacts per team for V-ORD (04 s11.3): an ATTACK target that is not visible now is still accepted while the
## team saw it within `ghost_timeout_s` (order_rules.json, 30 s), the client's ghost marker. The server samples
## `SimView.visible_ids(team)` every `period` ticks (not per tick: 2 Hz is far below the ghost timeout) and keeps the
## tick each enemy id was last seen. Pure bookkeeping on integers; no sim writes.

const PERIOD_TICKS: int = 15
const TEAMS: int = 8

var timeout_ticks: int = 0
var period: int = PERIOD_TICKS
var _seen: Array[Dictionary] = []   ## per team: EntityId -> tick last seen
var _last_sample: int = -1000


func _init(ghost_timeout_s: float, tick_hz: int) -> void:
	timeout_ticks = roundi(ghost_timeout_s * tick_hz)
	for _t: int in TEAMS:
		var m: Dictionary[int, int] = {}
		_seen.append(m)


## Records what `teams` see, once per `period` ticks; also drops entries older than the timeout.
func observe(view: SimView, teams: PackedInt32Array, tick: int) -> void:
	if tick - _last_sample < period:
		return
	_last_sample = tick
	for t: int in teams:
		if t < 0 or t >= TEAMS:
			continue
		var d: Dictionary[int, int] = _seen[t]
		for id: int in view.visible_ids(t):
			if view.team(id) != t:
				d[id] = tick
		_prune(d, tick)


## Marks `id` as seen by `team` at `tick` (tests, and a contact the caller already knows).
func note(team: int, id: int, tick: int) -> void:
	if team >= 0 and team < TEAMS:
		var d: Dictionary[int, int] = _seen[team]
		d[id] = tick


## True when `team` saw `id` less than `timeout_ticks` before `tick`.
func is_fresh(team: int, id: int, tick: int) -> bool:
	if team < 0 or team >= TEAMS:
		return false
	var d: Dictionary[int, int] = _seen[team]
	return d.has(id) and tick - d[id] < timeout_ticks


func _prune(d: Dictionary[int, int], tick: int) -> void:
	for id: int in d.keys():
		if tick - d[id] >= timeout_ticks:
			var _e: bool = d.erase(id)
