class_name RtsActionMapper extends RefCounted
## Mouse, keyboard and gamepad -> the non-camera Tactical / Commander intents of 06 s3.3 (UX-71); RtsCameraMapper keeps
## CAM_* and ROSTER (P). Time comes from the `now_ms` arguments. Intents leave through `out` (kind, payload), so an
## event that binds nothing allocates nothing. Keys are physical keycodes. BindingStore covers flight and ground
## actions only, so these bindings are fixed. The caller fills the context flags (I9: input never reads the sim or ui).

const HOLD_MENU_MS: int = 400            ## 06 s3.3: hold RMB 0.4 s (and hold X) -> order radial
const HOLD_PAINT_MS: int = GestureRecognizer.LONG_PRESS_MS   ## 06 s3.3: hold A -> paint select
const HOLD_QUICK_FLY_MS: int = 500       ## 06 s3.3: hold Y 0.5 s
const HOLD_WHEEL_MS: int = 400           ## 06 s3.3: hold R3 -> ping wheel
const GROUP_HOLD_KEY_MS: int = 500       ## 06 s3.3: hold 1-9 -> assign
const GROUP_HOLD_PAD_MS: int = 600       ## 06 s3.3: hold D-pad -> assign
const DOUBLE_MS: int = GestureRecognizer.DOUBLE_TAP_MS
const DOUBLE_DU: float = GestureRecognizer.DOUBLE_TAP_DU
const SLOP_DU: float = GestureRecognizer.TAP_SLOP_DU         ## LMB travel past this is a box drag, not a click
const JUMP_REPEAT_MS: int = 3000         ## RB pressed again within this steps to an older alert
const PARAMS_PATH: String = "res://content/ui/rts.json"      ## paint_* (06 s7.2)
const PAD_GROUPS: Array[int] = [JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT]
const _KEY_SOURCE: int = 100             ## press ids: mouse button index, _KEY_SOURCE + group slot, _PAD_SOURCE + button
const _PAD_SOURCE: int = 200

## Callable(kind: StringName, payload: Dictionary).
var out: Callable
## LMB / T / RMB / Esc and A / RB / B drive the ghost and nothing else; arming drops their pending presses only.
var placement_armed: bool = false:
	set(v):
		if v and not placement_armed:
			var dropped: bool = _presses.erase(MOUSE_BUTTON_LEFT)
			dropped = _presses.erase(MOUSE_BUTTON_RIGHT) or dropped
			if _presses.erase(_PAD_SOURCE + JOY_BUTTON_A) or dropped:
				_drops += 1
		placement_armed = v
var drawer_focused: bool = false    ## pad LB / RB are tabs, face buttons and D-pad belong to the drawer; Esc / B = BACK
var has_selection: bool = false     ## Esc / B clear the selection (DESELECT)
var viewport_size: Vector2 = Vector2.ZERO   ## du; its centre is the gamepad reticle


class Press extends RefCounted:
	var t0: int
	var pos: Vector2
	var hold_ms: int
	var fired: bool = false
	var dragging: bool = false
	var add: bool = false

	func _init(p_t0: int, p_pos: Vector2, p_hold_ms: int, p_add: bool = false) -> void:
		t0 = p_t0
		pos = p_pos
		hold_ms = p_hold_ms
		add = p_add


var _presses: Dictionary[int, Press] = {}
var _mouse_pos: Vector2 = Vector2.ZERO
var _peek_press: int = -1
var _drops: int = 0   # bumped when presses are dropped, so `poll` stops walking a changed dictionary
var _tap_id: int = -1
var _tap_ms: int = 0
var _tap_pos: Vector2 = Vector2.ZERO
var _jumps: int = 0
var _jump_ms: int = -JUMP_REPEAT_MS - 1
var _live_axes: Dictionary[int, bool] = {}
var _paint_min: float = 0.0
var _paint_max: float = 0.0
var _paint_grow_s: float = 1.0


func _init() -> void:
	var d: Dictionary = Glyphs.as_dict(JSON.parse_string(FileAccess.get_file_as_string(PARAMS_PATH)))
	_paint_min = d.get("paint_min_du", _paint_min)
	_paint_max = d.get("paint_max_du", _paint_max)
	_paint_grow_s = d.get("paint_grow_s", _paint_grow_s)


## Pending presses, double-tap memory and axes are forgotten (the router calls this when the mode changes).
func reset() -> void:
	_drops += 1
	_presses.clear()
	_peek_press = -1
	_live_axes.clear()
	_tap_id = -1
	_jump_ms = -JUMP_REPEAT_MS - 1


## One device event in RTS mode. True when an Esc or gamepad B press was acted on here: the router consumes it.
func feed(event: InputEvent, now_ms: int) -> bool:
	if event.device == InputEvent.DEVICE_ID_EMULATION:
		return false
	if event is InputEventMouseButton:
		_mouse(event as InputEventMouseButton, now_ms)
	elif event is InputEventMouseMotion:
		_motion(event as InputEventMouseMotion)
	elif event is InputEventKey:
		return _key(event as InputEventKey, now_ms)
	elif event is InputEventJoypadButton:
		return _pad(event as InputEventJoypadButton, now_ms)
	elif event is InputEventJoypadMotion:
		var jm: InputEventJoypadMotion = event as InputEventJoypadMotion
		_live_axes[jm.axis] = absf(jm.axis_value) > RtsCameraMapper.PAD_DEADZONE
	return false


## PEEK mode: View / B / Tab leave the peek (06 s3.3 "Exit peek") on release of a press made in PEEK, so the press that
## opened the peek does not close it again and no button is still down when flight resumes. True for a gamepad B press
## or release taken here.
func feed_peek(event: InputEvent) -> bool:
	var id: int = -1
	if event is InputEventKey:
		var k: InputEventKey = event as InputEventKey
		if k.physical_keycode == KEY_TAB and not k.echo:
			id = _KEY_SOURCE
	elif event is InputEventJoypadButton:
		var b: InputEventJoypadButton = event as InputEventJoypadButton
		if b.button_index == JOY_BUTTON_BACK or b.button_index == JOY_BUTTON_B:
			id = _PAD_SOURCE + b.button_index
	if id < 0:
		return false
	var is_b: bool = id == _PAD_SOURCE + JOY_BUTTON_B
	if event.is_pressed():
		_peek_press = id
		return is_b
	if _peek_press != id:
		return false
	_peek_press = -1
	_send(Intents.PEEK, {Intents.K_ON: false})
	return is_b


## Hold thresholds and the growing paint circle.
func poll(now_ms: int) -> void:
	var drops: int = _drops
	for id: int in _presses:
		var p: Press = _presses[id]
		if p.dragging or p.hold_ms <= 0 or now_ms - p.t0 < p.hold_ms:
			continue
		if not p.fired:
			_hold_began(id, p, now_ms)
		elif id == _PAD_SOURCE + JOY_BUTTON_A:
			_paint(p, now_ms, true)
		if drops != _drops:
			return   # a listener changed the mode or armed a placement; the rest waits for the next tick


## Gamepad ghost: the map moves under the reticle, so BUILD_MOVE follows while a stick or trigger is deflected.
func tick_ghost() -> void:
	if placement_armed and _live_axes.values().has(true):
		_send(Intents.BUILD_MOVE, {Intents.K_POS: viewport_size * 0.5})


func _mouse(e: InputEventMouseButton, now_ms: int) -> void:
	var id: int = e.button_index
	if id != MOUSE_BUTTON_LEFT and id != MOUSE_BUTTON_RIGHT:
		return
	_mouse_pos = e.position
	if not e.pressed:
		_release(id, now_ms)
	elif placement_armed:
		if id == MOUSE_BUTTON_LEFT:
			_send(Intents.BUILD_CONFIRM, {Intents.K_POS: e.position})
		else:
			_send(Intents.BUILD_CANCEL, {})
	else:
		var hold: int = HOLD_MENU_MS if id == MOUSE_BUTTON_RIGHT else 0
		_presses[id] = Press.new(now_ms, e.position, hold, e.shift_pressed)


func _motion(e: InputEventMouseMotion) -> void:
	_mouse_pos = e.position
	if placement_armed:
		_send(Intents.BUILD_MOVE, {Intents.K_POS: e.position})
		return
	var p: Press = _presses.get(MOUSE_BUTTON_LEFT)
	if p == null:
		return
	if not p.dragging and p.pos.distance_to(e.position) <= SLOP_DU:
		return
	p.dragging = true
	_box(p, e.position, true)


func _key(e: InputEventKey, now_ms: int) -> bool:
	var code: int = e.physical_keycode
	if e.echo:
		return false
	if code >= KEY_1 and code <= KEY_9:
		var slot: int = code - KEY_1
		if not e.pressed:
			_release(_KEY_SOURCE + slot, now_ms)
		elif e.ctrl_pressed:
			_send(Intents.GROUP_ASSIGN, {Intents.K_SLOT: slot})
		else:
			_presses[_KEY_SOURCE + slot] = Press.new(now_ms, Vector2.ZERO, GROUP_HOLD_KEY_MS)
		return false
	if not e.pressed:
		return false
	match code:
		KEY_ESCAPE:
			return _cancel()
		KEY_T:
			if placement_armed:
				_send(Intents.BUILD_ROTATE, {Intents.K_STEPS: 1})
		KEY_R:
			_send(Intents.POSSESS, {Intents.K_POS: _mouse_pos})
		KEY_F:
			_send(Intents.QUICK_FLY, {})
		KEY_O:
			_send(Intents.ORDER_MENU, {Intents.K_POS: _mouse_pos, Intents.K_OPEN: true})
		KEY_SPACE:
			if not drawer_focused:
				_send(Intents.JUMP_ALERT, {Intents.K_INDEX: -1})
		KEY_B:
			_send(Intents.DRAWER, {Intents.K_OPEN: true, Intents.K_INDEX: 0})
		KEY_N:
			_send(Intents.DRAWER, {Intents.K_OPEN: true, Intents.K_INDEX: 1})
		KEY_V:
			_send(Intents.ORDER, {Intents.K_ORDER: &"follow"})
		KEY_G:
			_send(Intents.PING, {Intents.K_POS: _mouse_pos})
	return false


## Esc: exactly one of cancel placement, leave the drawer, clear the selection; with none of them the press is left to
## `ui_cancel` (the screen stack's own single back).
func _cancel() -> bool:
	if placement_armed:
		_send(Intents.BUILD_CANCEL, {})
	elif drawer_focused:
		_send(Intents.BACK, {})
	elif has_selection:
		_send(Intents.DESELECT, {})
	else:
		return false
	return true


func _pad(e: InputEventJoypadButton, now_ms: int) -> bool:
	var button: int = e.button_index
	var id: int = _PAD_SOURCE + button
	if not e.pressed:
		_release(id, now_ms)
		return false
	var centre: Vector2 = viewport_size * 0.5
	match button:
		JOY_BUTTON_B:   # gamepad B has no ui_cancel route in the screen stack: BACK when nothing else takes it
			if not _cancel():
				_send(Intents.BACK, {})
			return true
		JOY_BUTTON_A:
			if placement_armed:
				_send(Intents.BUILD_CONFIRM, {Intents.K_POS: centre})
			elif not drawer_focused:
				_presses[id] = Press.new(now_ms, centre, HOLD_PAINT_MS)
		JOY_BUTTON_RIGHT_SHOULDER:
			if placement_armed:
				_send(Intents.BUILD_ROTATE, {Intents.K_STEPS: 1})
			elif drawer_focused:
				_send(Intents.DRAWER, {Intents.K_OPEN: true, Intents.K_STEPS: 1})
			else:
				_jump(now_ms)
		JOY_BUTTON_LEFT_SHOULDER:
			if drawer_focused:
				_send(Intents.DRAWER, {Intents.K_OPEN: true, Intents.K_STEPS: -1})
			else:
				_send(Intents.DRAWER, {Intents.K_OPEN: true})
		JOY_BUTTON_START:
			_send(Intents.MENU, {})
		JOY_BUTTON_RIGHT_STICK:
			_presses[id] = Press.new(now_ms, centre, HOLD_WHEEL_MS)
		JOY_BUTTON_X:
			if not drawer_focused:
				_presses[id] = Press.new(now_ms, centre, HOLD_MENU_MS)
		JOY_BUTTON_Y:
			if not drawer_focused:
				_presses[id] = Press.new(now_ms, centre, HOLD_QUICK_FLY_MS)
		_:
			if PAD_GROUPS.has(button) and not drawer_focused:
				_presses[id] = Press.new(now_ms, centre, GROUP_HOLD_PAD_MS)
	return false


func _jump(now_ms: int) -> void:
	_jumps = _jumps + 1 if now_ms - _jump_ms <= JUMP_REPEAT_MS else 0
	_jump_ms = now_ms
	_send(Intents.JUMP_ALERT, {Intents.K_INDEX: _jumps if _jumps > 0 else -1})


## The press ran past its threshold (seen by `poll`, or by a release that arrived before the next poll).
func _hold_began(id: int, p: Press, now_ms: int) -> void:
	p.fired = true
	if id == MOUSE_BUTTON_RIGHT or id == _PAD_SOURCE + JOY_BUTTON_X:
		_send(Intents.ORDER_MENU, {Intents.K_POS: p.pos, Intents.K_OPEN: true})
	elif id == _PAD_SOURCE + JOY_BUTTON_A:
		_paint(p, now_ms, true)
	elif id == _PAD_SOURCE + JOY_BUTTON_Y:
		_send(Intents.QUICK_FLY, {})
	elif id == _PAD_SOURCE + JOY_BUTTON_RIGHT_STICK:
		_send(Intents.PING_WHEEL, {Intents.K_OPEN: true, Intents.K_POS: p.pos})
	else:
		_send(Intents.GROUP_ASSIGN, {Intents.K_SLOT: _slot_of(id)})


func _release(id: int, now_ms: int) -> void:
	var p: Press = _presses.get(id)
	if p == null:
		return   # pressed in another mode or consumed by the ghost / drawer
	var _e: bool = _presses.erase(id)
	if not p.fired and not p.dragging and p.hold_ms > 0 and now_ms - p.t0 >= p.hold_ms:
		_hold_began(id, p, now_ms)
	if id == MOUSE_BUTTON_LEFT:
		if p.dragging:
			_box(p, _mouse_pos, false)
		else:
			_select(id, _mouse_pos, p.add, now_ms)
	elif id == MOUSE_BUTTON_RIGHT or id == _PAD_SOURCE + JOY_BUTTON_X:
		if p.fired:
			_send(Intents.ORDER_MENU, {Intents.K_POS: p.pos, Intents.K_OPEN: false})
		else:
			_send(Intents.ORDER_CONTEXT, {Intents.K_POS: p.pos, Intents.K_ADD: p.add})
	elif id == _PAD_SOURCE + JOY_BUTTON_A:
		if p.fired:
			_paint(p, now_ms, false)
		else:
			_select(id, p.pos, false, now_ms)
	elif id == _PAD_SOURCE + JOY_BUTTON_Y:
		if not p.fired:
			_send(Intents.POSSESS, {Intents.K_POS: p.pos})
	elif id == _PAD_SOURCE + JOY_BUTTON_RIGHT_STICK:
		if p.fired:
			_send(Intents.PING_WHEEL, {Intents.K_OPEN: false, Intents.K_POS: p.pos})
		else:
			_send(Intents.PING, {Intents.K_POS: p.pos})
	elif not p.fired:
		var kind: StringName = Intents.GROUP_JUMP if _second_tap(id, Vector2.ZERO, now_ms) else Intents.GROUP_SELECT
		_send(kind, {Intents.K_SLOT: _slot_of(id)})


func _select(id: int, pos: Vector2, add: bool, now_ms: int) -> void:
	if _second_tap(id, pos, now_ms) and not add:
		_send(Intents.SELECT_SAME, {Intents.K_POS: pos})
	else:
		_send(Intents.SELECT, {Intents.K_POS: pos, Intents.K_ADD: add})


## True for the second tap of a pair on the same source; a third tap starts a new pair.
func _second_tap(id: int, pos: Vector2, now_ms: int) -> bool:
	if _tap_id == id and now_ms - _tap_ms <= DOUBLE_MS and _tap_pos.distance_to(pos) <= DOUBLE_DU:
		_tap_id = -1
		return true
	_tap_id = id
	_tap_ms = now_ms
	_tap_pos = pos
	return false


func _slot_of(id: int) -> int:
	return id - _KEY_SOURCE if id < _PAD_SOURCE else PAD_GROUPS.find(id - _PAD_SOURCE)


func _box(p: Press, to: Vector2, on: bool) -> void:
	var rect: Rect2 = Rect2(p.pos, Vector2.ZERO).expand(to)
	_send(Intents.SELECT_BOX, {Intents.K_RECT: rect, Intents.K_ADD: p.add, Intents.K_ON: on})


## The paint circle grows from the moment the hold is recognised (rts.json paint_*; paint adds).
func _paint(p: Press, now_ms: int, on: bool) -> void:
	var t: float = clampf(float(now_ms - p.t0 - p.hold_ms) / (_paint_grow_s * 1000.0), 0.0, 1.0)
	_send(Intents.SELECT_PAINT, {Intents.K_CENTER: viewport_size * 0.5,
		Intents.K_RADIUS: lerpf(_paint_min, _paint_max, t), Intents.K_ADD: true, Intents.K_ON: on})


func _send(kind: StringName, payload: Dictionary) -> void:
	if out.is_valid():
		out.call(kind, payload)
