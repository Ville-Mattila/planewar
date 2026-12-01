class_name WreckHookPromptView extends Control
## The "{key}: hook wreck" prompt of the Chase HUD (UX-52; scenes/ui/wreck_hook_prompt.tscn). Data from WreckHookPrompt.

var message: String = ""


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func set_message(s: String) -> void:
	message = s
	queue_redraw()


func _draw() -> void:
	if message == "":
		return
	var fs: int = int(maxf(WreckHookPrompt.param("font_du"), HudMath.param("font_du_min")))
	draw_rect(Rect2(Vector2.ZERO, size), UiTokens.UI_BG_1)
	HudText.text(self, Vector2(0.0, size.y * 0.5 + float(fs) * 0.35), message, UiTokens.UI_TEXT, fs,
			HORIZONTAL_ALIGNMENT_CENTER, size.x)
