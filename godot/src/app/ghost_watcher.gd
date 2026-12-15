class_name GhostWatcher extends RefCounted
## UX-69 (06 s7.4, R0 C2-35): offline there is no ROSTER_REMOVE message, so the watcher derives it from the viewer's visible set.
## `observe` compares the other teams' ships, structures and ground units visible to `team` with the last call: one that
## left the set while still alive is a ROSTER_REMOVE with reason OUT_OF_VISION (a ghost at its last position); one that died
## is DEATH (no ghost); one that is back is `on_sighted`. Wrecks are not tracked. Call at a few Hz, not every frame.

var tracker: GhostTracker = GhostTracker.new()
var team: int = -1
var _pos: Dictionary = {}    ## id -> last known position
var _def: Dictionary = {}    ## id -> def id
var _team: Dictionary = {}   ## id -> team
var _cur: Dictionary = {}


func _init(p_team: int = -1) -> void:
	team = p_team
	tracker.local_team = p_team


func observe(view: SimView, now_s: float) -> void:
	_cur.clear()
	for id: int in view.visible_ids(team):
		var t: int = view.team(id)
		if t == team or EntityId.is_wreck(id):
			continue
		_cur[id] = true
		if not _pos.has(id):
			tracker.on_sighted(id)
		_pos[id] = view.pos(id)
		_def[id] = view.def_id(id)
		_team[id] = t
	for id: int in _pos.keys():
		if _cur.has(id):
			continue
		var reason: int = Protocol.RosterRemoveReason.OUT_OF_VISION if view.alive(id) else Protocol.RosterRemoveReason.DEATH
		var p: Vector3 = _pos[id]
		var d: int = _def[id]
		var tm: int = _team[id]
		tracker.on_removed(id, reason, d, tm, p, now_s)
		var _a: bool = _pos.erase(id)
		var _b: bool = _def.erase(id)
		var _c: bool = _team.erase(id)
	tracker.tick(now_s)
