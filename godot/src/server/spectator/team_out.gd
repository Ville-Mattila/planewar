class_name TeamOut extends RefCounted
## Eliminated players watching in place (NET-70; R0 A-209, 04 s13.3), one per ServerSession: the teams the sim marked
## defeated while the match went on. A member's own link gets `ServerPeer.team_out`: commands and input refused, no
## TEAM_STATE, and on its next tier-C tick the all-seeing view with a KEYFRAME(ALL) (ServerFeed), never delayed. It keeps
## seat, session, secret and team, and is not a spectator of `spectators_max`. A defeat in the match's last tick is not
## recorded: the match is over, so nobody switches and no PLAYER_STATUS says TEAM_OUT.

var mask: int = 0                           ## bit per team


func has(team: int) -> bool:
	return team >= 0 and (mask >> team) & 1 != 0


## Once per tick, after the drained events have set the session phase. A team's defeat eliminates a player of it in that
## tick (MatchJudge), so only PLAYER_ELIMINATED is looked at.
func track(s: ServerSession) -> void:
	if s.phase != Protocol.SessionPhase.PLAYING:
		return
	var view: SimView = s.world().view()
	for e: SimEvent in s.last_events:
		if e.kind != SimEvent.Kind.PLAYER_ELIMINATED or has(e.team) or not view.team_state(e.team).eliminated:
			continue
		mask |= 1 << e.team
		for p: ServerPeer in s.peers():
			if p.link.state == ClientLink.State.PLAYING:
				mark(p)


## A seated peer of a defeated team (also at its LOADED: a member away at the defeat watches from the next join).
func mark(p: ServerPeer) -> void:
	p.team_out = p.team_out or (not p.spectating and has(p.link.team))
