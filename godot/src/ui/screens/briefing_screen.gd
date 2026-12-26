class_name BriefingScreen extends ScreenBase
## Mission briefing (06 s8 table: Campaign map, briefing -> Loading). Shows the mission title and body from locale keys.
## enter args: mission (String id from static_screens.json mission_ids), assist_options (APP-03: the mission's
## `assist_options`, each a toggle, off at first; `assists_on` holds the ones switched on). scenes/ui/screens/briefing.tscn.

signal launch_requested(mission: StringName)
signal back_requested

var mission: StringName = &"m1"
var assists_on: PackedStringArray = PackedStringArray()
var _offered: PackedStringArray = PackedStringArray()
var _assist_box: VBoxContainer
var _box: VBoxContainer
var _title: Label
var _body: Label
var _launch: Button


func _ready() -> void:
	_box = ScreenKit.shell(self, 560.0)
	_box.add_child(ScreenKit.label(tr(&"ui.briefing.title"), int(ScreenParams.param("title_font_du"))))
	_title = ScreenKit.label("", 0, UiTokens.UI_ACCENT)
	_box.add_child(_title)
	_body = ScreenKit.label("")
	_box.add_child(_body)
	_assist_box = VBoxContainer.new()
	_box.add_child(_assist_box)
	var foot: HBoxContainer = ScreenKit.gap_row(self, HBoxContainer.new())
	_box.add_child(foot)
	var back: Button = ScreenKit.button(tr(&"ui.briefing.back"))
	ScreenKit.on(back.pressed, func() -> void: back_requested.emit())
	_launch = ScreenKit.button(tr(&"ui.briefing.launch"))
	ScreenKit.on(_launch.pressed, func() -> void: launch_requested.emit(mission))
	foot.add_child(back)
	foot.add_child(_launch)
	refresh()


func enter(args: Dictionary) -> void:
	var m: Variant = args.get("mission", "")
	var id: String = str(m)
	if not id.is_empty():
		mission = StringName(id)
	var offered: Array = args.get("assist_options", [])
	_offered = PackedStringArray(offered)
	assists_on = PackedStringArray()
	refresh()


## The toggle of an offered assist, null when the mission does not offer it.
func assist_button(id: String) -> Button:
	var i: int = _offered.find(id)
	return _assist_box.get_child(i) as Button if i >= 0 else null


func initial_focus() -> Control:
	return _launch


func handle_back() -> bool:
	back_requested.emit()
	return true


func title_text() -> String:
	return _title.text


func refresh() -> void:
	if _title == null:
		return
	_title.text = tr(CampaignModel.mission_title_key(mission))
	_body.text = tr(CampaignModel.briefing_body_key(mission))
	for c: Node in _assist_box.get_children():
		_assist_box.remove_child(c)
		c.queue_free()
	for id: String in _offered:
		var b: Button = ScreenKit.button(_assist_text(id))
		b.toggle_mode = true
		b.button_pressed = assists_on.has(id)
		ScreenKit.on(b.toggled, _on_assist.bind(id, b))
		_assist_box.add_child(b)


func _on_assist(on: bool, id: String, b: Button) -> void:
	var i: int = assists_on.find(id)
	if on and i < 0:
		var _a: bool = assists_on.append(id)
	elif not on and i >= 0:
		assists_on.remove_at(i)
	b.text = _assist_text(id)


func _assist_text(id: String) -> String:
	return tr(&"ui.campaign.assist.line").format({"name": tr(StringName("ui.briefing.assist." + id)),
			"value": tr(CampaignModel.assist_value_key(assists_on.has(id)))})
