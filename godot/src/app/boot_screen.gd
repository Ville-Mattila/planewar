class_name BootScreen extends FlowScreen
## Boot screen (06 s8 table `boot`): LOADING_CORE, LOADING_MAP_PACK, PREWARM, ERROR_NO_WEBGL2, WARN_STORAGE.
## `show_state` is fed by `BootFlow.progress`; the storage warning stays as a banner line (06 s9.1 "Storage").

const WIDTH_DU: float = 420.0   ## matches the main menu panel
const BAR_H_DU: float = 12.0

var state: StringName = BootFlow.LOADING_CORE
var _status: Label
var _bar: ProgressBar
var _banner: Label


func _ready() -> void:
	var box: VBoxContainer = ScreenKit.shell(self, WIDTH_DU)
	box.add_child(ScreenKit.label(tr(&"ui.boot.title"), int(ScreenParams.param("title_font_du"))))
	_status = ScreenKit.label("")
	box.add_child(_status)
	_bar = ProgressBar.new()
	_bar.max_value = 1.0
	_bar.show_percentage = false
	_bar.custom_minimum_size = Vector2(0.0, BAR_H_DU)
	box.add_child(_bar)
	_banner = ScreenKit.label("", 0, UiTokens.UI_TEXT_DIM)
	box.add_child(_banner)
	show_state(state, 0.0)


func show_state(p_state: StringName, fraction: float) -> void:
	if p_state == BootFlow.WARN_STORAGE:
		if _banner != null:
			_banner.text = tr(&"ui.boot.state.warn_storage")
		return
	state = p_state
	if _status == null:
		return
	_status.text = tr(StringName("ui.boot.state." + String(p_state)))
	_bar.value = fraction


func status_text() -> String:
	return _status.text if _status != null else ""


func banner_text() -> String:
	return _banner.text if _banner != null else ""
