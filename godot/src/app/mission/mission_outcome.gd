class_name MissionOutcome extends RefCounted
## APP-03 (02 s16.2): the medal of a finished mission and what the Results screen shows of it. Bronze = complete,
## silver = plus any one optional, gold = every optional, within par and no assist option (C3-10: an assist caps at silver).

const BRONZE: StringName = &"bronze"
const SILVER: StringName = &"silver"
const GOLD: StringName = &"gold"


## `par_s` <= 0: the mission has no par time. &"" for a mission that was not won.
static func medal(states: Array[ObjectiveState], won: bool, elapsed_s: float, par_s: float, assisted: bool) -> StringName:
	if not won:
		return &""
	var optionals: int = 0
	var done: int = 0
	for o: ObjectiveState in states:
		if o.optional:
			optionals += 1
			done += 1 if o.status == ObjectiveState.Status.DONE else 0
	if done == optionals and not assisted and (par_s <= 0.0 or elapsed_s <= par_s):
		return GOLD
	return SILVER if done > 0 else BRONZE


## The `mission` block of the Results args (translated text, so `ui` needs no campaign type).
static func summary(s: MissionSession) -> Dictionary:
	var won: bool = s.result() == MissionRuntime.Result.WON
	var rows: Array = []
	for o: ObjectiveState in s.runtime.objective_states():
		var status: String = "done" if o.status == ObjectiveState.Status.DONE else ("failed" if o.status == ObjectiveState.Status.FAILED else "open")
		if won and o.constraint and o.status == ObjectiveState.Status.PENDING:
			status = "done"
		rows.append({"text": MissionText.objective(o), "status": status, "optional": o.optional})
	var par: float = Def.num(s.def.medals.get("par_s", 0))
	return {"id": String(s.id), "title_key": String(CampaignModel.mission_title_key(MissionCatalog.screen_id(s.id))), "won": won,
			"lost_by": "" if won else _lost_text(s), "objectives": rows, "time_s": s.runtime.elapsed_s(), "par_s": par,
			"medal": String(medal(s.runtime.objective_states(), won, s.runtime.elapsed_s(), par, s.runtime.assist_used()))}


static func _lost_text(s: MissionSession) -> String:
	var by: StringName = s.runtime.lost_by()
	for o: ObjectiveState in s.runtime.objective_states():
		if o.id == by:
			return MissionText.objective(o)
	for f: Variant in s.def.fail:
		var entry: Dictionary = f
		if StringName(str(entry.get("kind", ""))) == by:
			return MissionText.fail(entry)
	return String(TranslationServer.translate(&"ui.mission.fail.match_end"))
