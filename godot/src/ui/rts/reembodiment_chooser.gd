class_name ReembodimentChooser extends RefCounted
## Re-embodiment chooser (docs/06 s7.6): opened by the host after the death cam; three 64 du choices, keys 1/2/3 and
## gamepad A/X/Y: the nearest same-class unit (with distance), the Core (Commander view) and the Roster. No choice within
## `chooser_timeout_s` -> Tactical over the Core, nothing possessed.

enum Choice { SAME_CLASS, CORE, ROSTER, TIMEOUT }

signal chosen(choice: Choice, command: Command)

var open: bool = false
var left_s: float = 0.0
var same_class_id: int = -1        ## -1 when no such unit; the choice is then disabled
var same_class_dist_m: float = 0.0
var _player: int = 0


## `def_id` is the dead unit's def, `from` its position; the nearest living own-team unit of that def is offered.
func start(v: SimView, player: int, team: int, def_id: int, from: Vector3) -> void:
	_player = player
	open = true
	left_s = RtsParams.param("chooser_timeout_s")
	same_class_id = -1
	var best: float = INF
	for id: int in v.ships():
		if v.alive(id) and v.team(id) == team and v.def_id(id) == def_id and v.possessor(id) < 0:
			var d: float = v.pos(id).distance_to(from)
			if d < best:
				best = d
				same_class_id = id
				same_class_dist_m = d


func available(choice: Choice) -> bool:
	return open and (choice != Choice.SAME_CLASS or same_class_id >= 0)


func tick(dt: float) -> void:
	if not open:
		return
	left_s = maxf(left_s - dt, 0.0)
	if left_s <= 0.0:
		_finish(Choice.TIMEOUT, null)


## Pick by index 0-2 (keys 1/2/3; gamepad A/X/Y). False when closed or unavailable.
func choose(index: int) -> bool:
	if index < 0 or index >= int(RtsParams.param("chooser_choices")) or not available(index as Choice):
		return false
	var cmd: Command = Command.possess(_player, same_class_id) if index == Choice.SAME_CLASS else null
	_finish(index as Choice, cmd)
	return true


func _finish(c: Choice, cmd: Command) -> void:
	open = false
	chosen.emit(c, cmd)


## True when the result puts the camera in Tactical over the Core with nothing possessed (TIMEOUT).
static func is_default_view(c: Choice) -> bool:
	return c == Choice.TIMEOUT


## Index 0-2 for a physical key 1/2/3 (-1 otherwise).
static func index_for_key(keycode: int) -> int:
	return keycode - KEY_1 if keycode >= KEY_1 and keycode <= KEY_3 else -1


## Index 0-2 for the gamepad buttons A / X / Y (-1 otherwise).
static func index_for_button(button: int) -> int:
	match button:
		JOY_BUTTON_A:
			return 0
		JOY_BUTTON_X:
			return 1
		JOY_BUTTON_Y:
			return 2
	return -1
