class_name FleetPayloads extends RefCounted
## The request bodies of the FleetManager API (04 s9.3; NET-30), static. Field sets and ranges are those of
## `server-ops/fleet-manager/src/requests.ts`; both are held to `test/net/server/fixtures/fleet_payloads.json`.


static func heartbeat(tick: int, phase: int, connected: PackedInt32Array, p95_tick_ms: float, bytes_out_per_s: int,
		entities: int) -> Dictionary:
	return {"tick": tick, "phase": phase, "connected": Array(connected), "p95_tick_ms": maxf(p95_tick_ms, 0.0),
			"bytes_out_per_s": maxi(bytes_out_per_s, 0), "entities": maxi(entities, 0)}


## `players`: `MatchStats.player_rows`. `result_hash` is MatchEndMsg's over the same tick, winner and scores.
static func result(config: MatchConfig, reason: int, r: MatchResult, result_hash: PackedByteArray,
		players: Array[Dictionary], replay_object: String) -> Dictionary:
	var values: Array[int] = []
	for t: int in config.team_count:
		values.append(clampi(r.structure_value[t] if t < r.structure_value.size() else 0, 0, MatchEndMsg.U32_MAX))
	return {"tick": r.tick, "reason": reason, "winner_team": r.winner_team, "result_hash": result_hash.hex_encode(),
			"mode": String(config.mode), "vs_bot": config.vs_bot, "rating_weight": clampf(config.rating_weight, 0.0, 1.0),
			"structure_value": values, "players": players, "replay_object": replay_object}


static func abort(reason: int) -> Dictionary:
	return {"reason": reason}


## Chat message ids are u64, which a JSON number does not survive: they travel as decimal strings.
static func report(reporter_user_id: String, reported_user_id: String, chat_msg_ids: PackedInt64Array,
		category: String, tick: int) -> Dictionary:
	var ids: Array[String] = []
	for id: int in chat_msg_ids:
		ids.append(u64_text(id))
	return {"reporter_user_id": reporter_user_id, "reported_user_id": reported_user_id, "chat_msg_ids": ids,
			"category": category, "tick": tick}


## The unsigned decimal text of the 64 bits of `v`.
static func u64_text(v: int) -> String:
	if v >= 0:
		return str(v)
	var q: int = floori(float((v >> 1) & 0x7FFFFFFFFFFFFFFF) / 5.0)   # floor(unsigned / 10), off by rounding
	var rest: int = v - q * 10
	while rest < 0:
		q -= 1
		rest += 10
	while rest > 9:
		q += 1
		rest -= 10
	return str(q) + str(rest)
