class_name CampaignModel extends RefCounted
## Campaign map rules (06 s8 table: LOCKED, AVAILABLE, COMPLETE per mission) and the assist toggle keys (06 s8, A11Y-12).
## Pure: the screen passes completion flags in mission order; missions are linear, the first is always open.

enum MissionState { LOCKED, AVAILABLE, COMPLETE }


## A mission is COMPLETE when done; otherwise AVAILABLE when it is the first or its predecessor is complete.
static func mission_state(index: int, complete: bool, previous_complete: bool) -> MissionState:
	if complete:
		return MissionState.COMPLETE
	if index == 0 or previous_complete:
		return MissionState.AVAILABLE
	return MissionState.LOCKED


## The state of every mission from the completion flags, in order.
static func states(complete: PackedByteArray) -> Array[MissionState]:
	var out: Array[MissionState] = []
	for i: int in complete.size():
		var prev: bool = i > 0 and complete[i - 1] != 0
		out.append(mission_state(i, complete[i] != 0, prev))
	return out


## A locked mission cannot be opened; the button stays focusable but disabled.
static func openable(state: MissionState) -> bool:
	return state != MissionState.LOCKED


static func state_key(state: MissionState) -> StringName:
	match state:
		MissionState.LOCKED:
			return &"ui.campaign.state.locked"
		MissionState.AVAILABLE:
			return &"ui.campaign.state.available"
		MissionState.COMPLETE:
			return &"ui.campaign.state.complete"
	return &"ui.campaign.state.locked"


## Locale key of an assist's name, `ui.campaign.assist.<id>`.
static func assist_name_key(id: StringName) -> StringName:
	return StringName("ui.campaign.assist." + String(id))


## Locale key of a mission's title, `ui.campaign.mission.<id>`.
static func mission_title_key(id: StringName) -> StringName:
	return StringName("ui.campaign.mission." + String(id))


## Locale key of a mission's briefing body, `ui.briefing.<id>.body`.
static func briefing_body_key(id: StringName) -> StringName:
	return StringName("ui.briefing." + String(id) + ".body")


## The toggle line: "<name>: <on|off>" through the `ui.campaign.assist.line` format key.
static func assist_value_key(on: bool) -> StringName:
	return &"ui.campaign.assist.on" if on else &"ui.campaign.assist.off"
