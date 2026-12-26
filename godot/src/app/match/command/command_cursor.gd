class_name CommandCursor extends Node
## APP-05 (06 line 854): the mouse is captured while a pointer player flies (or aims a turret / drives) and free in RTS
## mode, in menus, on an open overlay and after focus loss. After focus loss (and on the web, which only grants the lock
## on a press) the next left press captures again; until then a hint says so. This is the one place that decides the
## mouse mode: it compares with the real mode every frame, so another writer cannot leave it captured in the RTS view.

var controller: MatchController = null
var want: bool = false                 ## the capture this match wants now
var needs_click: bool = false          ## capture waits for a press
var allowed: bool = true               ## false on the pause menu or an overlay (the host)
var set_mode_hook: Callable = Callable()   ## test seam: Callable(Input.MouseMode) instead of Input.mouse_mode
var get_mode_hook: Callable = Callable()   ## test seam: the real mode, when `set_mode_hook` stands in for it

var _last: Input.MouseMode = Input.MOUSE_MODE_VISIBLE


func _ready() -> void:
	needs_click = OS.has_feature("web")


func _process(_delta: float) -> void:
	refresh()


func refresh() -> void:
	want = allowed and controller != null and controller.is_running() and not controller.is_paused() \
			and controller.router.input_class() == InputClass.Kind.POINTER and _is_flying() \
			and not CommandContext.skip_offered(controller)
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
	if not set_mode_hook.is_valid():   # once more after every sibling has left: none may hand back a captured mouse
		Input.set_mouse_mode.call_deferred(Input.MOUSE_MODE_VISIBLE)


func _current() -> Input.MouseMode:
	if get_mode_hook.is_valid():
		var mode: Input.MouseMode = get_mode_hook.call()
		return mode
	return _last if set_mode_hook.is_valid() else Input.mouse_mode


func _apply(on: bool) -> void:
	var mode: Input.MouseMode = Input.MOUSE_MODE_CAPTURED if on else Input.MOUSE_MODE_VISIBLE
	var now: Input.MouseMode = _current()
	if on and _last == Input.MOUSE_MODE_CAPTURED and now != mode and OS.has_feature("web"):
		needs_click = true   # the browser dropped the lock; only a press gets it back
		return
	_last = mode
	if now == mode:
		return
	if set_mode_hook.is_valid():
		set_mode_hook.call(mode)
	else:
		Input.mouse_mode = mode
