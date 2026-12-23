class_name OnlineScreens extends RefCounted
## APP-02: where an ended online match sends the screen flow (06 s8), with its reason in the screen's args:
## MATCH_END -> RESULTS, a lost connection -> RECONNECTING, a refusal or a bad map -> MAIN_MENU (no edge leads there
## from a match, so the flow restarts at it).


static func route(flow: ScreenFlow, outcome: StringName, reason: int, slot: int, team: int) -> bool:
	var args: Dictionary = {"outcome": String(outcome), "reason": reason, "local_slot": slot, "local_team": team}
	if outcome == OnlineMatchController.MATCH_END:
		args["result"] = {"end_reason": reason}
		return flow.go(ScreenId.RESULTS, args)
	if outcome == OnlineMatchController.LOST:
		args["resync"] = false
		return flow.go(ScreenId.RECONNECTING, args)
	return flow.start(ScreenId.MAIN_MENU, args)
