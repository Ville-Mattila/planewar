class_name BriefingScreen extends ScreenBase
## Mission briefing (06 s8 table: Campaign map, briefing -> Loading). Shows the mission title and body from locale keys.
## enter args: mission (String id from static_screens.json mission_ids). scenes/ui/screens/briefing.tscn.

signal launch_requested(mission: StringName)
signal back_requested

var mission: StringName = &"m1"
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
	refresh()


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
