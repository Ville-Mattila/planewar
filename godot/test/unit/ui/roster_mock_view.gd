class_name RosterMockView extends SimView
## Mock SimView for the Roster tests (UX-70): player states, flown units and scores set by hand.

var states: Dictionary = {}    # slot -> PlayerStateView
var units: Dictionary = {}     # id -> def ordinal
var scores: Dictionary = {}    # slot -> Vector2i


func add_player(slot: int, team: int, kind: int, doctrine: StringName, possessed: int = 0, connected: bool = true, eliminated: bool = false, adj: int = -1) -> void:
	var ps: PlayerStateView = PlayerStateView.new()
	ps.slot = slot
	ps.team = team
	ps.kind = kind
	ps.doctrine = doctrine
	ps.possessed = possessed
	ps.connected = connected
	ps.eliminated = eliminated
	ps.adjutant_profile = adj
	states[slot] = ps


func player_state(slot: int) -> PlayerStateView:
	if states.has(slot):
		return states[slot]
	var open: PlayerStateView = PlayerStateView.new()
	open.kind = RosterModel.KIND_OPEN
	return open


func alive(id: int) -> bool:
	return units.has(id)


func def_id(id: int) -> int:
	return units.get(id, -1)


func player_score(slot: int) -> Vector2i:
	return scores.get(slot, Vector2i.ZERO)
