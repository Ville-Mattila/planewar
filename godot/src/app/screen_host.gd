class_name ScreenHost extends FlowScreen
## Adapts a ui `ScreenBase` scene (same four-method protocol, but ui cannot name `FlowScreen`, D1) to what `ScreenFlow`
## hosts: it instantiates the scene as its only child and forwards enter / exit / handle_back / initial_focus.
## `inner` is the ui screen (connect its signals through `ScreenRoutes`).

var inner: ScreenBase = null
var _popping: bool = false


static func make(scene: PackedScene) -> ScreenHost:
	var h: ScreenHost = ScreenHost.new()
	h.inner = scene.instantiate() as ScreenBase
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	if h.inner != null:
		h.add_child(h.inner)
	return h


func enter(args: Dictionary) -> void:
	if inner != null:
		inner.enter(args)


func exit() -> void:
	if inner != null:
		inner.exit()


## ui screens answer B with `back_requested` and return true ("the host pops"). The host's pop is `pop_via`, which makes
## this return false for its own `flow.back()` so the flow pops instead of asking the screen again (no recursion).
func handle_back() -> bool:
	return not _popping and inner != null and inner.handle_back()


## The pop a screen's `back_requested` asks for.
func pop_via(flow: ScreenFlow) -> bool:
	_popping = true
	var popped: bool = flow.back()
	_popping = false
	return popped


func initial_focus() -> Control:
	return inner.initial_focus() if inner != null else null
