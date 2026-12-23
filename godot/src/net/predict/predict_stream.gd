class_name PredictStream extends RefCounted
## The pilot's input stream of one possession (04 s2.4, s5.2; R0 A-44): each tick's input (the fresh one, else the last
## with the momentary buttons cleared), quantised and pushed to the InputSender. The same for a predicted ship and for a
## ground unit or structure the client only sends input for; the per-entity meaning of the fields is the sim's.

var release_edge: bool = false              ## the last `push` newly pressed RELEASE
var _in: PilotInput = PilotInput.new()
var _last: PilotInput = PilotInput.new()
var _has_last: bool = false


func reset() -> void:
	_has_last = false
	release_edge = false


## The input of tick `t` (`input`, or the masked reuse when null; thrust zeroed on an `empty_tank`), pushed to `sender`.
## Returns the quantised input as sent (the sender's scratch; copy what you keep).
func push(sender: InputSender, t: int, input: PilotInput, empty_tank: bool) -> PilotInput:
	if input != null:
		PredictStep.copy_input(input, _in)
	elif _has_last:
		PredictStep.copy_input(_last, _in)
		_in.buttons &= InputBuffer.KEEP_BUTTONS              # A-44: a momentary action is never replayed
	else:
		PredictStep.neutral(_in)
	if empty_tank:
		_in.thrust = 0.0                                      # 04 s5.2: the server's empty tank, from the pilot block
	var prev: int = _last.buttons if _has_last else 0
	var q: PilotInput = sender.push(t, _in)
	release_edge = (q.buttons & PilotInput.RELEASE) != 0 and (prev & PilotInput.RELEASE) == 0
	PredictStep.copy_input(q, _last)
	_has_last = true
	return q
