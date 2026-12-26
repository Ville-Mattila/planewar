class_name MissionText extends RefCounted
## APP-03: the player-facing lines of objectives and fail conditions: `ui.mission.obj.<kind>` / `ui.mission.fail.<kind>`
## with the params filled in. A count above one shows `have/total`.

const OBJ_PREFIX: String = "ui.mission.obj."
const FAIL_PREFIX: String = "ui.mission.fail."


static func objective(o: ObjectiveState) -> String:
	var total: int = total_of(o)
	var line: String = _line(OBJ_PREFIX, o)
	if total > 1:
		var have: int = total if o.status == ObjectiveState.Status.DONE else floori(o.progress * float(total) + 0.001)
		line = "%s (%d/%d)" % [line, have, total]
	return line


## The line of a fail entry of the mission file (`{kind, params}`).
static func fail(entry: Dictionary) -> String:
	var o: ObjectiveState = ObjectiveState.new()
	o.kind = StringName(str(entry.get("kind", "")))
	o.params = entry.get("params", {})
	return _line(FAIL_PREFIX, o)


static func total_of(o: ObjectiveState) -> int:
	if o.kind == &"REACH_GATES":
		var gates: Array = o.params.get("features", o.params.get("points", []))
		return gates.size()
	return roundi(Def.num(o.params.get("count", 1)))


## "autocannon_turret" -> "Autocannon Turret".
static func def_name(id: String) -> String:
	return id.replace("_", " ").capitalize()


static func _line(prefix: String, o: ObjectiveState) -> String:
	var p: Dictionary = o.params
	var seconds: int = roundi(Def.num(p.get("s", p.get("seconds", 0))))
	return String(TranslationServer.translate(StringName(prefix + String(o.kind).to_lower()))).format({
			"def": def_name(str(p.get("def", ""))), "count": roundi(Def.num(p.get("count", 1))), "s": seconds,
			"alt": roundi(Def.num(p.get("min_alt_m", 0))), "amount": roundi(Def.num(p.get("amount", 0))),
			"resource": def_name(str(p.get("resource", ""))), "order": def_name(str(p.get("order", "")).to_lower()),
			"tier": def_name(str(p.get("tier", ""))), "min": roundi(Def.num(p.get("min_alive", 1)))})
