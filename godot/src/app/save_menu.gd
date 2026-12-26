class_name SaveMenu extends RefCounted
## UX-42: the app half of the Save/Load screen (06 s8 Pause). `args` builds what the screen shows, `wire` runs the
## chosen slot: a save writes and re-lists; a load is tried first (`MatchSaves.trial`), so a refused file leaves the
## running match as it was, and then goes through `MatchFlow.launch`.

const SAVE: String = "save"
const LOAD: String = "load"


static func args(mode: String, content: ContentSet, in_match: bool = true) -> Dictionary:
	return {"mode": mode, "rows": rows(mode, content), "in_match": in_match}


## Why a save that Continue or the list offered did not start: the list's own line for the file, never a generic one.
static func refusal(path: String, error: Error, content: ContentSet) -> StringName:
	var info: Dictionary = MatchSaves.probe_file(path, content)
	var state: int = info["state"]
	if state == MatchSaves.State.OK or state == MatchSaves.State.EMPTY:
		state = MatchSaves.State.INCOMPATIBLE if error == ERR_FILE_UNRECOGNIZED else MatchSaves.State.DAMAGED
	var fallback: StringName = SaveLoadModel.reason_key(state)
	return info.get("reason", fallback)


## One dictionary per listed slot (`SaveLoadModel`): the probe plus the slot id and the tick rate.
static func rows(mode: String, content: ContentSet) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: StringName in MatchSaves.ids():
		if mode == SAVE and not MatchSaves.MANUAL.has(id):
			continue
		var row: Dictionary = MatchSaves.probe(id, content)
		row["id"] = id
		row["tick_hz"] = content.rules.tick_hz
		out.append(row)
	return out


## `over`: the match has ended, so nothing is saved (loading it would never reach Results).
static func wire(flow: ScreenFlow, screen: SaveLoadScreen, controller: MatchController, content: ContentSet, over: bool) -> void:
	ScreenKit.on(screen.slot_chosen, func(id: StringName) -> void:
		if screen.model.mode == SaveLoadModel.Mode.SAVE:
			save(screen, controller, content, id, over)
		else:
			load_slot(flow, screen, content, id))


static func save(screen: SaveLoadScreen, controller: MatchController, content: ContentSet, id: StringName, over: bool) -> void:
	var err: Error = ERR_UNAVAILABLE if over else MatchSaves.write(controller, id)
	Log.info(&"match", "save %s: %d" % [id, err])
	screen.set_rows(rows(SAVE, content))
	if over:
		screen.show_notice(MatchFlow.NOTICE_MATCH_OVER)
	elif err != OK:
		screen.show_notice(MatchFlow.NOTICE_SAVE_FAILED)
	else:
		screen.show_saved(id)
	screen.focus_slot(id)


static func load_slot(flow: ScreenFlow, screen: SaveLoadScreen, content: ContentSet, id: StringName) -> void:
	var state: MatchSaves.State = MatchSaves.trial(id, content)
	if state != MatchSaves.State.OK:
		Log.warn(&"match", "load %s refused: %s" % [id, str(MatchSaves.State.find_key(state))])
		screen.show_notice(SaveLoadModel.reason_key(int(state)))
		return
	var _l: bool = MatchFlow.launch(flow, MatchRequest.saved(MatchSaves.file(id)))
