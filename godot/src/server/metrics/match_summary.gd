class_name MatchSummary extends RefCounted
## The per-match summary line at ENDED / ABORTED (04 s14; NET-35), as the fields of one `match_summary` log line: whole
## match tick percentiles per phase, and per player slot bytes, governor time, keyframe resets, strikes, reconnects.
## Slots only, never a name or an account.


static func fields(session: ServerSession, outcome: int, reason: int, replay_object: String) -> Dictionary:
	var budget: TickBudget = session.budget
	var tick_ms: Dictionary = {}
	for p: int in TickBudget.PHASE_COUNT + 1:
		var phase_name: String = TickBudget.NAMES[p] if p < TickBudget.PHASE_COUNT else "total"
		tick_ms[phase_name] = {"p50": float(budget.match_percentile_us(p, 0.5)) * 0.001,
				"p95": float(budget.match_percentile_us(p, 0.95)) * 0.001,
				"p99": float(budget.match_percentile_us(p, 0.99)) * 0.001}
	var total: SessionStats = session.stats.with_live(session.peers())
	var per_s: float = 1.0 / float(session.tick_hz())
	var players: Array[Dictionary] = []
	var resets: int = 0
	var reconnects: int = 0
	var governed: int = 0
	for slot: int in session.match_slots():
		resets += total.keyframe_resets[slot]
		reconnects += total.reconnects[slot]
		governed += total.governor_ticks[slot]
		players.append({"slot": slot, "bytes_out": total.bytes_out[slot], "bytes_in": total.bytes_in[slot],
				"governor_s": float(total.governor_ticks[slot]) * per_s, "keyframe_resets": total.keyframe_resets[slot],
				"strikes": total.strikes[slot], "reconnects": total.reconnects[slot]})
	return {"outcome": str(Protocol.SessionPhase.find_key(outcome)).to_lower(), "reason": reason, "ticks": budget.ticks,
			"tick_ms": tick_ms, "players": players, "governor_s": float(governed) * per_s, "keyframe_resets": resets,
			"strikes": total.strikes_total, "reconnects": reconnects, "replay": replay_object}
