class_name MatchResults extends RefCounted
## APP-04: the `result` dictionary the Results screen binds (ui `ResultsData.from_dict` keys), from the offline sim's
## `MatchResult` or from the MATCH_END the client decoded. Player names: "You", "Bot N" or "Player N".


static func offline(r: MatchResult, reason: int, setup: MatchSetup) -> Dictionary:
	var rows: Array = []
	for p: PlayerResult in r.players:
		var row: Dictionary = _row(p.slot, setup)
		row["team"] = p.team
		row.merge({"score_pilot": p.score_pilot, "score_commander": p.score_commander, "kills": p.kills,
				"manual_landings": p.manual_landings, "structures_destroyed": p.structures_destroyed, "sorties": p.sorties,
				"ore_mined": p.ore_mined, "ore_spent": p.ore_spent, "ice_delivered": p.ice_delivered,
				"pilot_time_s": Array(p.pilot_time_s), "medals": Array(p.medals)})
		rows.append(row)
	return {"winner_team": r.winner_team, "end_reason": reason, "tick": r.tick,
			"structure_value": Array(r.structure_value), "players": rows}


static func online(info: MatchEndInfo, setup: MatchSetup) -> Dictionary:
	var rows: Array = []
	for p: MatchEndRow in info.players:
		var row: Dictionary = _row(p.slot, setup)
		row.merge({"score_pilot": p.score_pilot, "score_commander": p.score_commander, "kills": p.kills,
				"manual_landings": p.manual_landings, "structures_destroyed": p.structures_destroyed, "sorties": p.sorties,
				"ore_mined": p.ore_mined, "ore_spent": p.ore_spent, "ice_delivered": p.ice_delivered,
				"pilot_time_s": Array(p.pilot_time_s), "medals": Array(p.medals)})
		rows.append(row)
	return {"winner_team": info.winner_team, "end_reason": info.reason, "tick": info.tick,
			"structure_value": Array(info.structure_value), "players": rows}


static func _row(slot: int, setup: MatchSetup) -> Dictionary:
	var s: MatchSlot = setup.slot_of(slot)
	var who: StringName = &"ui.match.name.player"
	if slot == setup.local_slot:
		who = &"ui.match.name.you"
	elif s != null and s.kind == PlayerTable.KIND_BOT:
		who = &"ui.match.name.bot"
	return {"slot": slot, "team": s.team if s != null else 0,
			"name": String(TranslationServer.translate(who)).format({"n": slot + 1})}
