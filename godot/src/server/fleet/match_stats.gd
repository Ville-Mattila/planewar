class_name MatchStats extends RefCounted
## What the result POST says about each player beyond the sim's PlayerResult (04 s9.3; NET-30), counted once per tick
## while PLAYING: ticks with a live link, whether the Adjutant ran for a connected human, and, at the end, who
## abandoned (a configured human without a link whose reconnect grace is over, or any of them when the match ends
## ABANDONED). A bot's row has an empty user_id; a configured human who never joined keeps theirs, as kind BOT.

var played: bool = false                    ## the match reached PLAYING: it ends with a result, else with an abort
var _connected_ticks: PackedInt32Array = PackedInt32Array()
var _adjutant: PackedByteArray = PackedByteArray()


func _init() -> void:
	var _a: int = _connected_ticks.resize(ServerSession.SLOTS)
	var _b: int = _adjutant.resize(ServerSession.SLOTS)


func sample(session: ServerSession, config: MatchConfig) -> void:
	played = true
	for slot: int in config.player_slot:
		if not LobbyPhase.connected(session, slot):
			continue
		_connected_ticks[slot] += 1
		var ps: PlayerStateView = session.world().view().player_state(slot)
		if ps != null and ps.adjutant_profile >= 0:
			_adjutant[slot] = 1


## One row per PlayerResult of `r`, in slot order.
func player_rows(session: ServerSession, config: MatchConfig, r: MatchResult, reason: int) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for p: PlayerResult in r.players:
		var i: int = config.player_slot.find(p.slot)
		var ps: PlayerStateView = session.world().view().player_state(p.slot)
		var gone: bool = i >= 0 and not LobbyPhase.connected(session, p.slot) \
				and (reason == Protocol.MatchEndReason.ABANDONED or not LobbyPhase.held(session, p.slot))
		rows.append(_row(p, config.player_user_id[i] if i >= 0 else "",
				ps.kind if ps != null else PlayerTable.KIND_BOT, gone))
	return rows


func _row(p: PlayerResult, user_id: String, kind: int, abandoned: bool) -> Dictionary:
	var u32: int = MatchEndMsg.U32_MAX
	var u16: int = MatchEndMsg.U16_MAX
	var times: Array[int] = []
	for c: int in ScoreLedger.CLASS_COUNT:
		times.append(clampi(p.pilot_time_s[c] if c < p.pilot_time_s.size() else 0, 0, u16))
	return {"user_id": user_id, "slot": p.slot, "team": p.team, "kind": kind,
			"score_pilot": clampi(p.score_pilot, 0, u32), "score_commander": clampi(p.score_commander, 0, u32),
			"kills": clampi(p.kills, 0, u16), "deaths": clampi(p.deaths, 0, u16),
			"structures_built": clampi(p.structures_built, 0, u16),
			"structures_destroyed": clampi(p.structures_destroyed, 0, u16),
			"manual_landings": clampi(p.manual_landings, 0, u16), "sorties": clampi(p.sorties, 0, u16),
			"ore_mined": clampi(p.ore_mined, 0, u32), "ore_spent": clampi(p.ore_spent, 0, u32),
			"ice_delivered": clampi(p.ice_delivered, 0, u32), "pilot_time_s": times, "medals": Array(p.medals),
			"adjutant_used": _adjutant[p.slot] != 0, "connected_ticks": _connected_ticks[p.slot], "abandoned": abandoned}
