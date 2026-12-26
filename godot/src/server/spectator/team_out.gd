class_name TeamOut extends RefCounted
## Eliminated players watching in place (NET-70; R0 A-209, 04 s13.3), one per ServerSession: the teams the sim marked
## defeated while the match went on. A member's own link gets `ServerPeer.team_out`: commands and input refused, no
## TEAM_STATE, and on its next tier-C tick the all-seeing view with a KEYFRAME(ALL) (ServerFeed), never delayed. It keeps
## seat, session, secret and team, and is not a spectator of `spectators_max`. A defeat in the match's last tick is not
## recorded: the match is over, so nobody switches and no PLAYER_STATUS says TEAM_OUT.

var mask: int = 0                           ## bit per team
var _read: bool = false                     ## the sim's state has been read once (a loaded match has no event left)


func has(team: int) -> bool:
	return team >= 0 and (mask >> team) & 1 != 0


## Once per tick, after the drained events have set the session phase. Defeated is the sim's state
## (`TeamStateView.eliminated`); it is read on the first playing tick and on every tick a player is eliminated (a team's
## defeat eliminates a player of it in that tick, MatchJudge), since `team_state` scans the entity store.
func track(s: ServerSession) -> void:
	if s.phase != Protocol.SessionPhase.PLAYING:
		return
	var due: bool = not _read
	for e: SimEvent in s.last_events:
		due = due or e.kind == SimEvent.Kind.PLAYER_ELIMINATED
	if not due:
		return
	_read = true
	var view: SimView = s.world().view()
	for team: int in GhostMemory.TEAMS:
		if has(team) or not view.team_state(team).eliminated:
			continue
		mask |= 1 << team
		for p: ServerPeer in s.peers():
			if p.link.state == ClientLink.State.PLAYING:
				mark(p)


## A seated peer of a defeated team (also at its LOADED: a member away at the defeat watches from the next join).
func mark(p: ServerPeer) -> void:
	p.team_out = p.team_out or (not p.spectating and has(p.link.team))
