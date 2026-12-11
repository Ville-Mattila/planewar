class_name SetupScreen extends ScreenBase
## Skirmish setup (06 s8 table: EDITING, INVALID (reason), READY) with the Lite caps notice on web and mobile offline.
## Thin: SetupModel decides. enter args: caps (the match_rules.json profile in use), lite (bool).
## scenes/ui/screens/setup_skirmish.tscn.

signal start_requested(players: int)
signal back_requested

var players: int = 2
var _slots_max: int = 2
var _lite: bool = false
var _caps: Dictionary = {}
var _box: VBoxContainer
var _notice: Label
var _count: Label
var _reason: Label
var _fewer: Button
var _more: Button
var _start: Button
var _back: Button


func _ready() -> void:
	_box = ScreenKit.shell(self, 520.0)
	_box.add_child(ScreenKit.label(tr(&"ui.setup.title"), int(ScreenParams.param("title_font_du"))))
	_notice = ScreenKit.label("")
	_box.add_child(_notice)
	var row: HBoxContainer = ScreenKit.gap_row(self, HBoxContainer.new())
	_box.add_child(row)
	_fewer = ScreenKit.button(tr(&"ui.setup.fewer"))
	ScreenKit.on(_fewer.pressed, func() -> void: _step(-1))
	_count = ScreenKit.label("")
	_count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_more = ScreenKit.button(tr(&"ui.setup.more"))
	ScreenKit.on(_more.pressed, func() -> void: _step(1))
	row.add_child(_fewer)
	row.add_child(_count)
	row.add_child(_more)
	_reason = ScreenKit.label("")
	_box.add_child(_reason)
	var foot: HBoxContainer = ScreenKit.gap_row(self, HBoxContainer.new())
	_box.add_child(foot)
	_back = ScreenKit.button(tr(&"ui.setup.back"))
	ScreenKit.on(_back.pressed, func() -> void: back_requested.emit())
	_start = ScreenKit.button(tr(&"ui.setup.start"))
	ScreenKit.on(_start.pressed, func() -> void: start_requested.emit(players))
	foot.add_child(_back)
	foot.add_child(_start)
	_slots_max = SetupModel.max_slots(_caps)
	players = SetupModel.default_players(_slots_max)
	refresh()


func enter(args: Dictionary) -> void:
	var c: Variant = args.get("caps", {})
	_caps = {}
	if c is Dictionary:
		var d: Dictionary = c
		_caps = d
	_lite = StaticParams.bool_of(args, "lite", false)
	_slots_max = SetupModel.max_slots(_caps)
	players = SetupModel.default_players(_slots_max)
	refresh()


func initial_focus() -> Control:
	return _more if not _more.disabled else _start


## Back leaves the setup; ScreenFlow pops when the host does not consume it.
func handle_back() -> bool:
	back_requested.emit()
	return true


func can_start() -> bool:
	return SetupModel.status(players, _slots_max) == SetupModel.Status.READY


func refresh() -> void:
	if _count == null:
		return
	_count.text = str(players)
	_notice.visible = SetupModel.show_cap_notice(_lite)
	if _notice.visible:
		_notice.text = tr(&"ui.setup.cap_notice").format(SetupModel.cap_params(_caps))
	_reason.text = tr(SetupModel.reason_key(players, _slots_max)) if not can_start() else tr(&"ui.setup.ready")
	_fewer.disabled = players <= int(StaticParams.param("min_players"))
	_more.disabled = players >= _slots_max
	_start.disabled = not can_start()


## Moves the count by one step, clamped to the profile's range.
func _step(dir: int) -> void:
	players = SetupModel.clamp_players(players + dir, _slots_max)
	refresh()


func count_text() -> String:
	return _count.text


func start_button() -> Button:
	return _start
