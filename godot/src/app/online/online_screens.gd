class_name OnlineScreens extends RefCounted
## APP-02: where an ended online match sends the screen flow (06 s8), with its reason in the screen's args:
## MATCH_END -> RESULTS, a lost connection -> RECONNECTING, a refusal or a bad map -> MAIN_MENU (no edge leads there
## from a match, so the flow restarts at it). GAVE_UP (the reconnect window ran out) goes to MAIN_MENU too.


static func route(flow: ScreenFlow, outcome: StringName, reason: int, slot: int, team: int, winner: int = -1) -> bool:
	var args: Dictionary = {"outcome": String(outcome), "reason": reason, "local_slot": slot, "local_team": team}
	if outcome == OnlineMatchController.MATCH_END:
		args["result"] = {"end_reason": reason, "winner_team": winner}
		var _back: bool = resume(flow)   # a match that ended while reconnecting: RECONNECTING only leads back to MATCH
		return flow.go(ScreenId.RESULTS, args)
	if outcome == OnlineMatchController.LOST:
		args["resync"] = false
		return flow.go(ScreenId.RECONNECTING, args)
	return flow.start(ScreenId.MAIN_MENU, args)


## A recovered connection: RECONNECTING back to MATCH; false (nothing to do) on any other screen.
static func resume(flow: ScreenFlow) -> bool:
	return flow.current_id == ScreenId.RECONNECTING and flow.go(ScreenId.MATCH)
