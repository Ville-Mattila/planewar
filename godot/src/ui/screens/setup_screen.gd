class_name SetupScreen extends ScreenBase
## Skirmish setup (06 s8 table: EDITING, INVALID (reason), READY) with the Lite caps notice on web and mobile offline.
## Thin: SetupModel decides. enter args: caps (the match_rules.json profile in use), lite (bool), maps (ids, the ones
## this build ships), difficulties (bot tier ids) and difficulty (the preselected one); APP-04. The count steps by two
## (matches are two equal teams, 02 s9.0). Start reads `map_id` / `difficulty` beside `start_requested`.
## scenes/ui/screens/setup_skirmish.tscn.

signal start_requested(players: int)
signal back_requested

const TEAMS: int = 2

var players: int = 2
var map_id: StringName = &""
var difficulty: StringName = &""
var _maps: PackedStringArray = PackedStringArray()
var _difficulties: PackedStringArray = PackedStringArray()
var _map_button: Button
var _difficulty_button: Button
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
	_map_button = ScreenKit.button("")
	ScreenKit.on(_map_button.pressed, func() -> void: _cycle_map())
	_box.add_child(_map_button)
	_difficulty_button = ScreenKit.button("")
	ScreenKit.on(_difficulty_button.pressed, func() -> void: _cycle_difficulty())
	_box.add_child(_difficulty_button)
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
	_maps = PackedStringArray(ResultsRow._arr(args, "maps"))
	_difficulties = PackedStringArray(ResultsRow._arr(args, "difficulties"))
	map_id = StringName(_maps[0]) if not _maps.is_empty() else &""
	var wanted: String = str(args.get("difficulty", ""))
	if not _difficulties.has(wanted):
		wanted = _difficulties[0] if not _difficulties.is_empty() else ""
	difficulty = StringName(wanted)
	refresh()


func map_button() -> Button:
	return _map_button


func difficulty_button() -> Button:
	return _difficulty_button


func _cycle_map() -> void:
	if not _maps.is_empty():
		map_id = StringName(_maps[(_maps.find(String(map_id)) + 1) % _maps.size()])
		refresh()


func _cycle_difficulty() -> void:
	if not _difficulties.is_empty():
		difficulty = StringName(_difficulties[(_difficulties.find(String(difficulty)) + 1) % _difficulties.size()])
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
	_map_button.visible = map_id != &""
	_map_button.text = tr(&"ui.setup.map").format({"name": tr(StringName("ui.setup.map." + String(map_id)))})
	_difficulty_button.visible = difficulty != &""
	_difficulty_button.text = tr(&"ui.setup.difficulty").format({"name": tr(StringName("ui.setup.difficulty." + String(difficulty)))})


## Moves the count by one step, clamped to the profile's range.
func _step(dir: int) -> void:
	players = SetupModel.clamp_players(players + dir * TEAMS, _slots_max)
	refresh()


func count_text() -> String:
	return _count.text


func start_button() -> Button:
	return _start
