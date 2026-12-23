class_name OnboardingPromptView extends Control
## The tutorial prompt card (06 s12, UX-36; scenes/ui/onboarding_prompt.tscn): icon first, then the text; idle escalation
## adds a pulsing icon, then an arrow (ghost hand on touch) at the step's anchor, then "Skip this step". Thin: state from
## OnboardingPrompter. The skip control takes a touch of any finger, a click, or a held pad button.

var store: BindingStore = null:
	set(v):
		store = v
		_refresh()
var glyph_set: StringName = &"kbm":
	set(v):
		glyph_set = v
		_refresh()
var reduced_motion: bool = false:     ## 06 s10: no icon pulse and no ghost-hand ripple, full alpha
	set(v):
		reduced_motion = v
		queue_redraw()

var _prompter: OnboardingPrompter = null
var _anchors: Dictionary = {}         ## anchor name -> Vector2 (view-local), set by the host
var _skip: Button = null
var _icon: AtlasTexture = null        ## kept: a texture freed after _draw renders as a solid square
var _touch_index: int = -1
var _clock_s: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_skip = Button.new()
	_skip.name = "Skip"
	_skip.focus_mode = Control.FOCUS_ALL
	add_child(_skip)
	var _c: int = _skip.pressed.connect(_on_skip)
	var _r: int = resized.connect(_layout)
	_refresh()


func bind(prompter: OnboardingPrompter) -> void:
	_prompter = prompter
	var _c: int = _prompter.changed.connect(_refresh)
	_refresh()


## Real on-screen position of an anchor (view-local du); without one the JSON fraction is used.
func set_anchor_point(anchor: StringName, at: Vector2) -> void:
	_anchors[anchor] = at
	queue_redraw()


func anchor_point(anchor: StringName) -> Vector2:
	var p: Variant = _anchors.get(anchor, null)
	if p is Vector2:
		return p
	return OnboardingBeats.anchor(anchor) * size


static func card_rect(view_size: Vector2) -> Rect2:
	var w: float = minf(OnboardingBeats.num("card_w_du"), view_size.x)
	return Rect2(Vector2((view_size.x - w) * 0.5, OnboardingBeats.num("card_y_du")), Vector2(w, OnboardingBeats.num("card_h_du")))


## Under the card's left end, so its centre stays on the left half (06 s4.3: the right half belongs to the flight controls).
static func skip_rect(view_size: Vector2) -> Rect2:
	var c: Rect2 = card_rect(view_size)
	return Rect2(Vector2(c.position.x, c.end.y + OnboardingBeats.num("pad_du")),
			Vector2(OnboardingBeats.num("skip_w_du"), OnboardingBeats.num("skip_h_du")))


static func font_size() -> int:
	return int(maxf(OnboardingBeats.num("font_du"), HudMath.param("font_du_min")))


## The prompt string now showing, "" when there is no step.
func text() -> String:
	var s: OnboardingStep = null if _prompter == null else _prompter.current()
	if s == null:
		return ""
	return OnboardingText.prompt(_prompter.mission, s, _prompter.have(), _prompter.input_kind, glyph_set, store)


## The notice now showing ("" none), e.g. that invert pitch was switched on.
func note_text() -> String:
	if _prompter == null or _prompter.note == &"":
		return ""
	return TranslationServer.translate(_prompter.note)


## Pulse strength at `clock_s` for the escalation `level`: 1 when still (no escalation or reduced motion).
func pulse_alpha(clock_s: float, level: OnboardingPrompter.Level) -> float:
	if reduced_motion or level == OnboardingPrompter.Level.NONE:
		return 1.0
	var wave: float = 0.5 + 0.5 * sin(clock_s * TAU * OnboardingBeats.num("pulse_hz"))
	return lerpf(OnboardingBeats.num("pulse_min_alpha"), 1.0, wave)


func skip_button() -> Button:
	return _skip


func _process(delta: float) -> void:
	_clock_s += delta
	if not reduced_motion and _prompter != null and _prompter.level() != OnboardingPrompter.Level.NONE:
		queue_redraw()


func _input(event: InputEvent) -> void:
	if _prompter == null:
		return
	if event is InputEventScreenTouch:
		_touch(event as InputEventScreenTouch)
	elif event is InputEventJoypadButton:
		var b: InputEventJoypadButton = event
		if b.button_index == OnboardingText.skip_button():
			_prompter.hold_skip(b.pressed)


## A release inside the skip button by the finger that pressed there; other fingers (stick, FIRE, throttle) pass through.
func _touch(t: InputEventScreenTouch) -> void:
	var inside: bool = _skip.visible and _skip.get_global_rect().has_point(t.position)
	if t.pressed and inside:
		_touch_index = t.index
	elif not t.pressed and t.index == _touch_index:
		_touch_index = -1
		if inside:
			_on_skip()
	else:
		return
	if is_inside_tree():
		get_viewport().set_input_as_handled()


func _on_skip() -> void:
	if _prompter != null:
		var _ok: bool = _prompter.skip()


func _layout() -> void:
	if _skip == null:
		return
	var r: Rect2 = skip_rect(size)
	_skip.position = r.position
	_skip.size = r.size
	queue_redraw()


func _refresh() -> void:
	if _skip == null:
		return
	var step: OnboardingStep = null if _prompter == null else _prompter.current()
	visible = step != null
	_icon = null if step == null else UiIcons.texture(step.icon)
	_skip.visible = visible and _prompter.level() == OnboardingPrompter.Level.SKIP
	if _prompter != null:
		_skip.text = OnboardingText.skip_text(_prompter.input_kind, glyph_set)
	_layout()


func _draw() -> void:
	var s: OnboardingStep = null if _prompter == null else _prompter.current()
	if s == null:
		return
	var card: Rect2 = card_rect(size)
	var pad: float = OnboardingBeats.num("pad_du")
	var icon: float = OnboardingBeats.num("icon_du")
	var fs: int = font_size()
	draw_rect(card, UiTokens.UI_BG_1)
	draw_rect(card, UiTokens.UI_LINE, false, 1.0)
	var alpha: float = pulse_alpha(_clock_s, _prompter.level())
	if _icon != null:
		draw_texture_rect(_icon, Rect2(card.position + Vector2(pad, (card.size.y - icon) * 0.5), Vector2(icon, icon)),
				false, Color(UiTokens.UI_ACCENT, alpha))
	var font: Font = get_theme_default_font()
	var at: Vector2 = card.position + Vector2(pad * 2.0 + icon, 0.0)
	var width: float = card.size.x - pad * 3.0 - icon
	var str_h: float = font.get_multiline_string_size(text(), HORIZONTAL_ALIGNMENT_LEFT, width, fs).y
	draw_multiline_string(font, at + Vector2(0.0, (card.size.y - str_h) * 0.5 + font.get_ascent(fs)), text(),
			HORIZONTAL_ALIGNMENT_LEFT, width, fs, -1, UiTokens.UI_TEXT)
	if note_text() != "":       # in the skip control's place: a step that just began cannot be offering a skip
		var strip: Rect2 = Rect2(Vector2(card.position.x, skip_rect(size).position.y), Vector2(card.size.x, card.size.y * 0.5))
		draw_rect(strip, UiTokens.UI_BG_1)
		draw_string(font, strip.position + Vector2(pad, (strip.size.y + font.get_ascent(fs)) * 0.5), note_text(),
				HORIZONTAL_ALIGNMENT_LEFT, strip.size.x - pad * 2.0, fs, UiTokens.UI_WARN)
	if _prompter.level() >= OnboardingPrompter.Level.ARROW:
		_draw_pointer(anchor_point(s.anchor), alpha)


## Touch draws a ghost fingertip with a ripple; other classes an arrow from the screen centre side.
func _draw_pointer(at: Vector2, alpha: float) -> void:
	var col: Color = Color(UiTokens.UI_FOCUS, alpha)
	if _prompter.input_kind == InputClass.Kind.TOUCH:
		var r: float = OnboardingBeats.num("hand_r_du")
		draw_circle(at, r, Color(UiTokens.UI_FOCUS, alpha * 0.5))
		draw_arc(at, r * (1.5 + 0.5 * alpha), 0.0, TAU, 32, col, 2.0)
		return
	var arrow: float = OnboardingBeats.num("arrow_du")
	var dir: Vector2 = (at - size * 0.5).normalized() if at.distance_to(size * 0.5) > 1.0 else Vector2.DOWN
	var tip: Vector2 = at - dir * arrow * 0.5
	var side: Vector2 = dir.orthogonal() * arrow * 0.5
	draw_line(tip - dir * arrow * 2.0, tip - dir * arrow, col, 4.0)
	draw_colored_polygon(PackedVector2Array([tip, tip - dir * arrow + side, tip - dir * arrow - side]), col)
