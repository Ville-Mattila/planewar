class_name RosterText extends RefCounted
## The one-line text of a Roster row (docs/06 s7.7). Every word is a locale key; `def_names` maps def ordinal -> name.


static func line(r: RosterRow, def_names: Dictionary) -> String:
	var who: String = r.name
	if who.is_empty():
		who = TranslationServer.translate(&"ui.roster.bot" if r.connection == RosterRow.Connection.BOT else &"ui.roster.player").format({"n": r.slot + 1})
	var flying: String = TranslationServer.translate(&"ui.roster.commanding")
	if r.flying_id != 0:
		var dn: String = def_names.get(r.flying_def, "?")
		flying = dn
	var parts: PackedStringArray = PackedStringArray([
		TranslationServer.translate(&"ui.roster.who").format({"name": who, "team": r.team + 1}),
		String(r.doctrine) if r.doctrine != &"" else "-",
		flying,
		TranslationServer.translate(RosterModel.connection_key(r.connection)),
		TranslationServer.translate(&"ui.roster.score").format({"p": r.pilot_score, "c": r.commander_score}),
	])
	if r.auto_economy:
		var _n: int = parts.append(TranslationServer.translate(&"ui.roster.auto_economy"))
	return "  |  ".join(parts)
