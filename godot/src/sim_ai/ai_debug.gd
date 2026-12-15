class_name AiDebug extends RefCounted
## AI-32 (05 s1.3 / s4.3 / s7.2): read-only debug data for the bot inspector overlay and tests. Never touches the sim; reads
## `AiState` and nothing else, so it is determinism-neutral. Allocates one Dictionary per call: inspector use, never a think path.

const _NAMES: PackedStringArray = ["NONE", "LAUNCH", "PATROL", "INTERCEPT", "ENGAGE", "EXTEND", "EVADE", "BOMB", "RETURN", "DOCKED",
		"PULL_UP", "MOVE", "HOLD", "GUARD", "ESCORT", "LOITER", "FLEE", "SEARCH", "FERRY_PICK", "LOAD", "FERRY_DROP", "TOW", "CAPTURE",
		"PICK_FIELD", "TO_FIELD", "MINE", "TO_REFINERY", "QUEUE", "UNLOAD", "SIEGE", "RELOCATE", "TRACK", "OFFLINE", "IDLE"]   ## AiTag.Tag order


## The HUD / inspector name of an `AiTag.Tag` ordinal (`&"?"` for one this build does not know).
static func tag_name(tag: int) -> StringName:
	return StringName(_NAMES[tag]) if tag >= 0 and tag < _NAMES.size() else &"?"


## `{registered, id, class, mode, tag, mode_since, prev_mode, target, aux_id, overlay, ov_flags, sub, wp, order_tick}` of the
## registered entity `id`; `{registered: false, id}` for one the AI does not drive (unknown, dead, stale generation).
static func unit_state(st: AiState, id: int) -> Dictionary:
	var s: int = EntityId.slot(id)
	if s <= 0 or s >= st.capacity or st.cls[s] == AiState.NO_CLASS or st.eid[s] != id:
		return {"registered": false, "id": id}
	return {"registered": true, "id": id, "class": st.cls[s], "mode": st.mode[s], "tag": tag_name(st.mode[s]),
			"mode_since": st.mode_since[s], "prev_mode": st.prev_mode[s], "target": st.target[s], "aux_id": st.aux_id[s],
			"overlay": st.overlay[s], "ov_flags": st.ov_flags[s], "sub": st.sub[s], "wp": st.wp[s], "order_tick": st.order_tick[s]}
