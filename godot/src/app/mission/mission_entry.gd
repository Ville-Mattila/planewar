class_name MissionEntry extends RefCounted
## APP-03: what the campaign screens hand to the match: the campaign list, the briefing's assist options and the
## `MatchRequest` of a LOADING entry that names a mission (briefing, first run).


static func campaign_args(ids: PackedStringArray) -> Dictionary:
	var missions: Array[Dictionary] = []
	for m: String in ids:
		var stem: StringName = MissionCatalog.stem_of(StringName(m))
		missions.append({"id": m, "complete": stem != &"" and CampaignProgress.is_complete(stem)})
	return {"missions": missions}


static func briefing_args(mission: StringName) -> Dictionary:
	return {"mission": String(mission), "assist_options": Array(MissionCatalog.assist_options(mission))}


## Null when the mission cannot be run. A first run (BootRoute) says so on the main menu.
static func request(args: Dictionary) -> MatchRequest:
	var assists: Array = args.get("assists", [])
	var session: MissionSession = MissionSession.open(StringName(str(args.get("mission", ""))), PackedStringArray(assists))
	if session == null:
		return null
	var r: MatchRequest = MatchRequest.skirmish(MissionSetup.build(session.def, Config.default_offline_caps_profile()))
	r.mission = session
	return r
