class_name SoakMatch
extends Node
## TA-34 nightly soak scene: bot-vs-bot matches for 30 sim-minutes with no NaN and no stall; tick times recorded.
##
## godot --headless --path godot res://test/soak/soak_match.tscn -- --config=standard [--ticks=N]
##   --config=<name>  test/soak/configs/<name>.json (standard | reduced | lite)
##   --ticks=N        shorten the run (local smoke); default: the config's minutes x 1800
## Exit 0 passed, 1 a check failed (SOAK_FAIL line), 2 bad arguments or config.

const CONFIG_DIR: String = "res://test/soak/configs/"
const TICKS_PER_FRAME: int = 30

var _runner: SoakRunner = null
var _printed: int = 0


func _ready() -> void:
	var config_name: String = ""
	var ticks: int = 0
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--config="):
			config_name = arg.substr(9)
		elif arg.begins_with("--ticks="):
			ticks = int(arg.substr(8))
	var config: SoakConfig = SoakConfig.load_file(CONFIG_DIR + config_name + ".json")
	if config.error != "":
		printerr("SOAK_CONFIG_ERROR %s" % config.error)
		set_process(false)
		get_tree().quit(2)
		return
	if ContentDB.content_set() == null:
		var loaded: Result = ContentDB.load_all()
		if not loaded.ok:
			printerr("SOAK_CONFIG_ERROR content: %s" % loaded.message)
			set_process(false)
			get_tree().quit(2)
			return
	_runner = SoakRunner.new(config, ContentDB.content_set(), ticks)
	print("SOAK_START config=%s caps=%s map=%s slots=%d minutes=%d" % [config.name, config.caps_profile,
		config.map_id, config.slots.size(), config.minutes])


func _process(_delta: float) -> void:
	var running: bool = _runner.advance(TICKS_PER_FRAME)
	while _printed < _runner.lines.size():
		print(_runner.lines[_printed])
		_printed += 1
	if not running:
		set_process(false)
		get_tree().quit(0 if _runner.failure == "" else 1)
