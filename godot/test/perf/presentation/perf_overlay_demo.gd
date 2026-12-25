extends Node
## TA-32 demo: the F3 overlay (shown from the start) over a moving drawn scene, saved as a PNG once at least
## SHOT_AFTER_MS have passed and N frames have been drawn. Windowed only (headless has no framebuffer):
##   "$GODOT_BIN" --path godot res://test/perf/presentation/perf_overlay_demo.tscn -- --frames=90 --shot=<png>

const OVERLAY_SCENE: String = "res://scenes/presentation/perf/perf_overlay.tscn"
const SHOT_AFTER_MS: int = 2500

var _frames: int = 90
var _shot: String = ""
var _n: int = 0
var _start_ms: int = 0
var _overlay: PerfOverlay = null
var _pad: Control = null


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--frames="):
			_frames = maxi(int(arg.trim_prefix("--frames=")), 1)
		elif arg.begins_with("--shot="):
			_shot = arg.trim_prefix("--shot=")
	_start_ms = Time.get_ticks_msec()
	_pad = Control.new()
	_pad.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pad.draw.connect(_draw_pad)
	add_child(_pad)
	var packed: PackedScene = load(OVERLAY_SCENE) as PackedScene
	_overlay = packed.instantiate() as PerfOverlay
	add_child(_overlay)
	_overlay.toggle()


func _draw_pad() -> void:
	var x: float = fmod(float(Time.get_ticks_msec()) * 0.3, 1100.0)
	_pad.draw_rect(Rect2(0.0, 0.0, 1280.0, 720.0), Color(0.08, 0.09, 0.11))
	_pad.draw_circle(Vector2(640.0, 360.0), 140.0, Color(0.3, 0.6, 0.9))
	_pad.draw_rect(Rect2(x, 560.0, 120.0, 90.0), Color(0.9, 0.5, 0.1))


func _process(_delta: float) -> void:
	_n += 1
	_pad.queue_redraw()
	if _n < _frames or Time.get_ticks_msec() - _start_ms < SHOT_AFTER_MS:
		return
	if _shot != "":
		var img: Image = get_viewport().get_texture().get_image()
		var _e: Error = img.save_png(_shot)
	get_tree().quit(0)
