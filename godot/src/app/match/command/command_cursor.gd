class_name CommandCursor extends Node
## APP-05 (06 line 854): the mouse is captured while a pointer player flies (or aims a turret / drives) and free in RTS
## mode, in menus, on an open overlay and after focus loss. After focus loss (and on the web, which only grants the lock
## on a press) the next left press captures again; until then a hint says so.

var controller: MatchController = null
var want: bool = false                 ## the capture this match wants now
var needs_click: bool = false          ## capture waits for a press
var allowed: bool = true               ## false on the pause menu or an overlay (the host)
var set_mode_hook: Callable = Callable()   ## test seam: Callable(Input.MouseMode) instead of Input.mouse_mode

var _applied: bool = false


func _ready() -> void:
	needs_click = OS.has_feature("web")


func _process(_delta: float) -> void:
	refresh()


func refresh() -> void:
	want = allowed and controller != null and controller.is_running() and not controller.is_paused() \
			and controller.router.input_class() == InputClass.Kind.POINTER and _is_flying()
	_apply(want and not needs_click)


func _is_flying() -> bool:
	var m: InputRouter.Mode = controller.router.current_mode()
	return m == InputRouter.Mode.FLIGHT or m == InputRouter.Mode.TURRET or m == InputRouter.Mode.GROUND


func _input(event: InputEvent) -> void:
	var b: InputEventMouseButton = event as InputEventMouseButton
	if b != null and b.pressed and b.button_index == MOUSE_BUTTON_LEFT and needs_click and allowed:
		needs_click = false
		refresh()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		needs_click = true
		_apply(false)


func _exit_tree() -> void:
	_apply(false)


func _apply(on: bool) -> void:
	if on == _applied:
		return
	_applied = on
	var mode: Input.MouseMode = Input.MOUSE_MODE_CAPTURED if on else Input.MOUSE_MODE_VISIBLE
	if set_mode_hook.is_valid():
		set_mode_hook.call(mode)
	else:
		Input.mouse_mode = mode
