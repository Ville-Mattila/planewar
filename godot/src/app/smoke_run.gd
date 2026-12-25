class_name SmokeRun extends Node
## APP-04: `-- --smoke-skirmish` on an exported build (CI export smoke): from the main menu starts a 1v1 skirmish through
## `MatchFlow.launch`, lets it run `TICKS` sim ticks and quits 0 with `OK_LINE`; 1 when it does not get there.

const FLAG: StringName = &"smoke-skirmish"
const OK_LINE: String = "planewar: skirmish ok"
const TICKS: int = 90
const LIMIT_MS: int = 120000

var match_flow: MatchFlow = null
var quit: Callable = Callable()   ## test seam: Callable(code: int); default quits the tree

var _start_ms: int = 0


func begin(p_match_flow: MatchFlow) -> void:
	match_flow = p_match_flow
	_start_ms = Time.get_ticks_msec()
	var content: ContentSet = ContentDB.content_set()
	var maps: PackedStringArray = SkirmishSetup.maps()
	if maps.is_empty() or not MatchFlow.launch(match_flow.flow, MatchRequest.skirmish(SkirmishSetup.build(content, 2,
			StringName(maps[0]), StringName(StaticParams.text("default_difficulty")), 1, Config.default_offline_caps_profile()))):
		_finish(1)


func _process(_delta: float) -> void:
	if match_flow == null:
		return
	var id: StringName = match_flow.flow.current_id
	if id == ScreenId.MATCH and match_flow.host.controller.tick() >= TICKS:
		print(OK_LINE)
		_finish(0)
	elif id == ScreenId.MAIN_MENU or Time.get_ticks_msec() - _start_ms > LIMIT_MS:
		_finish(1)


func _finish(code: int) -> void:
	match_flow = null
	if quit.is_valid():
		quit.call(code)
	else:
		get_tree().quit(code)
