class_name SaveLoadModel extends RefCounted
## UX-42 Save/Load list rules (06 s8 Pause: 3 manual slots + autosave). Pure. A row is {id: StringName, state: int,
## map: StringName, players: int, tick: int, tick_hz: int, unix: int}; `state` mirrors `MatchSaves.State` (test-pinned).

enum Mode { SAVE, LOAD }
enum RowState { EMPTY, OK, INCOMPATIBLE, DAMAGED }

var mode: Mode = Mode.SAVE
var in_match: bool = false          ## a load then throws away the running match
var armed: StringName = &""          ## the row waiting for its second press


static func mode_of(text: String) -> Mode:
	return Mode.LOAD if text == "load" else Mode.SAVE


static func selectable(p_mode: Mode, state: int) -> bool:
	return p_mode == Mode.SAVE or state == RowState.OK


## Overwriting a used slot, or loading over a running match, takes a second press.
func needs_confirm(state: int) -> bool:
	return state != RowState.EMPTY if mode == Mode.SAVE else in_match


## True when the press goes through; false arms the row.
func press(id: StringName, state: int) -> bool:
	if not selectable(mode, state):
		return false
	if needs_confirm(state) and armed != id:
		armed = id
		return false
	armed = &""
	return true


## The line under a slot that cannot be opened, &"" for a usable or empty one.
static func reason_key(state: int) -> StringName:
	match state:
		RowState.INCOMPATIBLE:
			return &"ui.save.incompatible"
		RowState.DAMAGED:
			return &"ui.save.damaged"
	return &""


static func slot_number(id: StringName) -> int:
	return String(id).trim_prefix("slot").to_int()


static func match_seconds(row: Dictionary) -> int:
	var hz: int = StaticParams.int_of(row, "tick_hz", 30)
	return floori(float(StaticParams.int_of(row, "tick", 0)) / float(maxi(hz, 1)))
