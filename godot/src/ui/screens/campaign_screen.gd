class_name CampaignScreen extends ScreenBase
## Campaign map (06 s8 table: LOCKED, AVAILABLE, COMPLETE per mission) with the assist toggles (06 s8, A11Y-12).
## Thin: CampaignModel decides the states. enter args: missions (Array of {id: String, complete: bool} in order).
## scenes/ui/screens/campaign.tscn. Choosing a mission opens the briefing (the host pushes it).

signal mission_chosen(id: StringName)
signal assist_changed(id: StringName, on: bool)
signal back_requested

var assists: Dictionary[StringName, bool] = {}
var _missions: Array[Dictionary] = []
var _box: VBoxContainer
var _mission_box: VBoxContainer
var _assist_box: VBoxContainer
var _mission_buttons: Array[Button] = []
var _assist_buttons: Dictionary[StringName, Button] = {}


func _ready() -> void:
	_box = ScreenKit.shell(self, 560.0)
	_box.add_child(ScreenKit.label(tr(&"ui.campaign.title"), int(ScreenParams.param("title_font_du"))))
	_mission_box = VBoxContainer.new()
	_box.add_child(_mission_box)
	_box.add_child(ScreenKit.label(tr(&"ui.campaign.assists"), 0, UiTokens.UI_ACCENT))
	_assist_box = VBoxContainer.new()
	_box.add_child(_assist_box)
	for raw: String in StaticParams.id_list("assist_ids"):
		assists[StringName(raw)] = false
	_build_assists()
	var back: Button = ScreenKit.button(tr(&"ui.campaign.back"))
	ScreenKit.on(back.pressed, func() -> void: back_requested.emit())
	_box.add_child(back)
	refresh()


func enter(args: Dictionary) -> void:
	_missions = []
	var raw: Variant = args.get("missions", [])
	if raw is Array:
		var arr: Array = raw
		for m: Variant in arr:
			if m is Dictionary:
				var d: Dictionary = m
				_missions.append(d)
	_rebuild_missions()


func initial_focus() -> Control:
	for b: Button in _mission_buttons:
		if not b.disabled:
			return b
	for id: StringName in _assist_buttons:
		return _assist_buttons[id]
	return null


func handle_back() -> bool:
	back_requested.emit()
	return true


func mission_states() -> Array[CampaignModel.MissionState]:
	var flags: PackedByteArray = PackedByteArray()
	for m: Dictionary in _missions:
		var _f: bool = flags.append(1 if StaticParams.bool_of(m, "complete", false) else 0)
	return CampaignModel.states(flags)


func mission_button(index: int) -> Button:
	return _mission_buttons[index] if index >= 0 and index < _mission_buttons.size() else null


func assist_button(id: StringName) -> Button:
	return _button_for(id)


## Flips one assist and tells the host; the new value is in `assists`.
func toggle_assist(id: StringName) -> void:
	if not assists.has(id):
		return
	assists[id] = not assists[id]
	var b: Button = _button_for(id)
	if b != null:
		b.set_pressed_no_signal(assists[id])
	_refresh_assist_text(id)
	assist_changed.emit(id, assists[id])


func _button_for(id: StringName) -> Button:
	if _assist_buttons.has(id):
		return _assist_buttons[id]
	return null


func _rebuild_missions() -> void:
	if _mission_box == null:
		return
	for c: Node in _mission_box.get_children():
		c.queue_free()
		_mission_box.remove_child(c)
	_mission_buttons.clear()
	var states: Array[CampaignModel.MissionState] = mission_states()
	for i: int in _missions.size():
		var id: StringName = StringName(str(_missions[i].get("id", "")))
		var state: CampaignModel.MissionState = states[i]
		var b: Button = ScreenKit.button(_mission_text(id, state))
		b.disabled = not CampaignModel.openable(state)
		ScreenKit.on(b.pressed, func() -> void: mission_chosen.emit(id))
		_mission_box.add_child(b)
		_mission_buttons.append(b)


func _mission_text(id: StringName, state: CampaignModel.MissionState) -> String:
	return tr(&"ui.campaign.mission.line").format({
		"title": tr(CampaignModel.mission_title_key(id)),
		"state": tr(CampaignModel.state_key(state)),
	})


func _build_assists() -> void:
	for id: StringName in assists:
		var b: Button = ScreenKit.button("")
		b.toggle_mode = true
		ScreenKit.on(b.pressed, func() -> void: toggle_assist(id))
		_assist_box.add_child(b)
		_assist_buttons[id] = b
		_refresh_assist_text(id)


func _refresh_assist_text(id: StringName) -> void:
	var b: Button = _button_for(id)
	if b == null:
		return
	b.text = tr(&"ui.campaign.assist.line").format({
		"name": tr(CampaignModel.assist_name_key(id)),
		"value": tr(CampaignModel.assist_value_key(assists[id])),
	})


func refresh() -> void:
	_rebuild_missions()
