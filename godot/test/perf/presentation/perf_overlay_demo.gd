extends Node
## TA-32 demo: the F3 overlay over a flat backdrop, shown from the start, saved as a PNG after N frames.
## Windowed only (headless has no framebuffer to read):
##   "$GODOT_BIN" --path godot res://test/perf/presentation/perf_overlay_demo.tscn -- --frames=90 --shot=<png>

const OVERLAY_SCENE: String = "res://scenes/presentation/perf/perf_overlay.tscn"

var _frames: int = 90
var _shot: String = ""
var _n: int = 0
var _overlay: PerfOverlay = null


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--frames="):
			_frames = maxi(int(arg.trim_prefix("--frames=")), 1)
		elif arg.begins_with("--shot="):
			_shot = arg.trim_prefix("--shot=")
	var bg: ColorRect = ColorRect.new()
	bg.color = Color(0.08, 0.09, 0.11)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var packed: PackedScene = load(OVERLAY_SCENE) as PackedScene
	var overlay: PerfOverlay = packed.instantiate() as PerfOverlay
	add_child(overlay)
	_overlay = overlay
	overlay.toggle()


func _process(_delta: float) -> void:
	_n += 1
	if _n == _frames - 1 and _overlay != null:
		var _s: String = _overlay.sample_now()
	if _n < _frames:
		return
	if _shot != "":
		var img: Image = get_viewport().get_texture().get_image()
		var _e: Error = img.save_png(_shot)
	get_tree().quit(0)
