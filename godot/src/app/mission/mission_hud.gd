class_name MissionHud extends Control
## APP-03: the mission panel at the top right of the HUD: the objectives and what loses the mission, the latest dialogue
## line and, when a new trainer is waiting, the button that flies it. It never eats input outside that button.

signal fly_requested

var panel: PanelContainer = null
var offer: Button = null
var _lines: VBoxContainer = null
var _dialogue: Label = null
var _shown: Array = []   ## the row texts and colours now drawn


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel = PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.offset_left = -ScreenParams.param("mission_panel_w_du")
	panel.offset_top = ScreenParams.param("mission_panel_y_du")
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	add_child(panel)
	var box: VBoxContainer = VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(box)
	_lines = VBoxContainer.new()
	_lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_lines)
	_dialogue = ScreenKit.label("", 0, UiTokens.UI_ACCENT)
	_dialogue.visible = false
	box.add_child(_dialogue)
	offer = ScreenKit.button("")
	offer.visible = false
	ScreenKit.on(offer.pressed, func() -> void: fly_requested.emit())
	box.add_child(offer)


## `states` in file order, then the fail entries of the mission file.
func show_state(states: Array[ObjectiveState], fails: Array) -> void:
	var rows: Array = []
	for o: ObjectiveState in states:
		var status: String = "done" if o.status == ObjectiveState.Status.DONE else ("failed" if o.status == ObjectiveState.Status.FAILED else "open")
		var text: String = tr(StringName("ui.mission.status." + status)).format({"text": MissionText.objective(o)})
		if o.optional:
			text = tr(&"ui.mission.optional").format({"text": text})
		var colour: Color = UiTokens.UI_OK if status == "done" else (UiTokens.UI_DANGER if status == "failed" else
				(UiTokens.UI_TEXT_DIM if o.optional else UiTokens.UI_TEXT))
		rows.append([text, colour])
	for f: Variant in fails:
		var entry: Dictionary = f
		rows.append([tr(&"ui.mission.fail_line").format({"text": MissionText.fail(entry)}), UiTokens.UI_WARN])
	if rows == _shown:
		return
	_shown = rows
	for c: Node in _lines.get_children():
		_lines.remove_child(c)
		c.queue_free()
	for r: Array in rows:
		var colour: Color = r[1]
		_lines.add_child(ScreenKit.label(str(r[0]), int(ScreenParams.param("mission_font_du")), colour))


## The rows now drawn, top to bottom.
func row_texts() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for r: Array in _shown:
		var _a: bool = out.append(str(r[0]))
	return out


## The dialogue line; "" hides it.
func show_dialogue(text: String) -> void:
	_dialogue.text = text
	_dialogue.visible = text != ""


func dialogue_text() -> String:
	return _dialogue.text


func show_offer(on: bool) -> void:
	if on:
		offer.text = tr(&"ui.mission.fly_new")
	offer.visible = on
