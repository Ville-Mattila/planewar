class_name AboutScreen extends ScreenBase
## About and credits (06 s6 Settings tab "About": versions, licences, privacy, support). Static text from locale keys;
## the version string is passed by the host. enter args: version (String). scenes/ui/screens/about.tscn.

signal back_requested

const LINE_KEYS: Array[StringName] = [
	&"ui.about.credits",
	&"ui.about.licences",
	&"ui.about.privacy",
]

var _version: String = ""
var _box: VBoxContainer
var _version_label: Label


func _ready() -> void:
	_box = ScreenKit.shell(self, 560.0)
	_box.add_child(ScreenKit.label(tr(&"ui.about.title"), int(ScreenParams.param("title_font_du"))))
	_version_label = ScreenKit.label("")
	_box.add_child(_version_label)
	for key: StringName in LINE_KEYS:
		_box.add_child(ScreenKit.label(tr(key)))
	var back: Button = ScreenKit.button(tr(&"ui.about.back"))
	ScreenKit.on(back.pressed, func() -> void: back_requested.emit())
	_box.add_child(back)
	refresh()


func enter(args: Dictionary) -> void:
	_version = str(args.get("version", ""))
	refresh()


func initial_focus() -> Control:
	for c: Node in _box.get_children():
		if c is Button:
			return c as Button
	return null


func handle_back() -> bool:
	back_requested.emit()
	return true


func version_text() -> String:
	return _version_label.text


func refresh() -> void:
	if _version_label == null:
		return
	_version_label.text = tr(&"ui.about.version").format({"version": _version if not _version.is_empty() else "-"})
