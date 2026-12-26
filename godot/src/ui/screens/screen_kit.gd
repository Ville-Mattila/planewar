class_name ScreenKit extends RefCounted
## Builders shared by the match overlays (UX-27): labels and buttons at the screens.json sizes, and the dimmed centred
## panel. Text comes from the caller (`tr(key)`); nothing literal lives here.


static func font_px() -> int:
	return maxi(int(ScreenParams.param("font_du")), int(HudMath.param("font_du_min")))


## Connects without leaking the Error (warnings are errors).
static func on(sig: Signal, cb: Callable) -> void:
	var _e: int = sig.connect(cb)


static func label(text: String, size_du: int = 0, color: Color = UiTokens.UI_TEXT) -> Label:
	var l: Label = Label.new()
	l.text = text
	l.add_theme_font_size_override(&"font_size", size_du if size_du > 0 else font_px())
	l.add_theme_color_override(&"font_color", color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


static func button(text: String) -> Button:
	var b: Button = Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_ALL
	b.custom_minimum_size = Vector2(0.0, ScreenParams.param("button_h_du"))
	b.add_theme_font_size_override(&"font_size", font_px())
	return b


## Dim backdrop plus a centred panel; returns the VBox the screen fills.
static func shell(root: Control, min_width_du: float) -> VBoxContainer:
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	var dim: ColorRect = ColorRect.new()
	dim.color = Color(UiTokens.UI_BG_0, ScreenParams.param("dim_alpha"))
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(dim)
	var centre: CenterContainer = CenterContainer.new()
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(centre)
	var panel: PanelContainer = PanelContainer.new()
	panel.custom_minimum_size = Vector2(min_width_du, 0.0)
	centre.add_child(panel)
	var margin: MarginContainer = MarginContainer.new()
	for side: StringName in [&"margin_left", &"margin_right", &"margin_top", &"margin_bottom"]:
		margin.add_theme_constant_override(side, 16)
	panel.add_child(margin)
	var box: VBoxContainer = VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 8)
	margin.add_child(box)
	return box


## UX-42: a canvas as low as a phone's (06 s4.1 COMPACT), where a `shell` column of buttons does not fit.
static func compact(screen: Control) -> bool:
	return screen.size.y > 0.0 and screen.size.y < UiScale.param("compact_below_height_du")


## UX-42: the scroll list of a `shell` takes what the canvas leaves, so what is under it (Back) stays on screen.
static func fit_list(screen: Control, box: VBoxContainer, scroll: ScrollContainer, max_du: float) -> void:
	var panel: Control = box.get_parent().get_parent() as Control
	var rest: float = panel.get_combined_minimum_size().y - scroll.custom_minimum_size.y
	var room: float = screen.size.y - rest - 2.0 * ScreenParams.param("match_pause_margin_du")
	var h: float = clampf(room, ScreenParams.param("button_h_du"), max_du)
	if not is_equal_approx(h, scroll.custom_minimum_size.y):
		scroll.custom_minimum_size.y = h


## Inner padding for a focusable list inside a ScrollContainer (UX-53, A11Y-13): the focus stylebox's largest
## expand_margin, read from the theme, so the offset focus ring is not clipped at the scroll rect. 0 without a focus style.
static func focus_pad(host: Control) -> int:
	return focus_pad_of(host.get_theme_stylebox(&"focus", &"Button"))


static func focus_pad_of(sb: StyleBox) -> int:
	var flat: StyleBoxFlat = sb as StyleBoxFlat
	if flat == null:
		return 0
	var horiz: int = maxi(int(flat.expand_margin_left), int(flat.expand_margin_right))
	var vert: int = maxi(int(flat.expand_margin_top), int(flat.expand_margin_bottom))
	return maxi(horiz, vert)


## Separation for a row of side-by-side buttons (UX-55, A11Y-13): focus_gap_factor (screens.json) x focus_pad, so a
## focused button's offset ring does not touch its neighbour's fill. Read from the theme of `host`, which must be in the tree.
static func row_gap(host: Control) -> int:
	return int(ScreenParams.param("focus_gap_factor")) * focus_pad(host)


## Applies row_gap(host) as the separation of `row` and returns it.
static func gap_row(host: Control, row: HBoxContainer) -> HBoxContainer:
	row.add_theme_constant_override(&"separation", row_gap(host))
	return row


## Wraps `content` in a MarginContainer padded by focus_pad(host). Call once `host` is in the tree; the caller adds
## the returned container to the ScrollContainer.
static func padded_for_focus(host: Control, content: Control) -> MarginContainer:
	var pad: int = focus_pad(host)
	var margin: MarginContainer = MarginContainer.new()
	for side: StringName in [&"margin_left", &"margin_right", &"margin_top", &"margin_bottom"]:
		margin.add_theme_constant_override(side, pad)
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_child(content)
	return margin
