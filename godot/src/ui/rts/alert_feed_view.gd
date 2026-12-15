class_name AlertFeedView extends Control
## The priority feed widget (docs/06 s4.4 / s7.4): up to 3 (COMPACT) or 6 (REGULAR) newest rows of 44 du, a 44 du filter
## button with one toggle per hideable lane, and the 3 s P0 centre banner. Rows are buttons, so a gamepad reaches them.
## Thin: AlertFeed owns the rules, the host calls `refresh` at 4 Hz and handles `jump_requested` via AlertJump.

signal jump_requested(item: AlertItem)

const ROW_DU: float = 44.0
const WIDTH_DU: float = 200.0
const FONT_DU: int = 9

var feed: AlertFeed = AlertFeed.new()
var profile: UiScale.Profile = UiScale.Profile.REGULAR

var _rows: Array[Button] = []
var _shown: Array[AlertItem] = []
var _filter: Button = null
var _lanes: HBoxContainer = null
var _banner: Label = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS
	_filter = Button.new()
	_filter.text = tr(&"ui.feed.filter")
	_filter.toggle_mode = true
	_filter.focus_mode = Control.FOCUS_ALL
	_filter.add_theme_font_size_override(&"font_size", FONT_DU)
	var _c: int = _filter.toggled.connect(func(on: bool) -> void: _lanes.visible = on)
	add_child(_filter)
	_lanes = HBoxContainer.new()
	_lanes.visible = false
	for lane: StringName in RtsParams.names("feed_hideable_lanes"):
		var b: Button = Button.new()
		b.toggle_mode = true
		b.button_pressed = true
		b.text = tr(StringName("ui.feed.lane.%s" % String(lane).to_lower()))
		b.focus_mode = Control.FOCUS_ALL
		b.add_theme_font_size_override(&"font_size", FONT_DU)
		var _d: int = b.toggled.connect(_on_lane.bind(lane))
		_lanes.add_child(b)
	add_child(_lanes)
	_banner = Label.new()
	_banner.visible = false
	_banner.add_theme_font_size_override(&"font_size", FONT_DU * 2)
	add_child(_banner)
	for i: int in AlertFeed.max_rows(UiScale.Profile.REGULAR):
		var r: Button = Button.new()
		r.focus_mode = Control.FOCUS_ALL
		r.alignment = HORIZONTAL_ALIGNMENT_LEFT
		r.clip_text = true
		r.add_theme_font_size_override(&"font_size", FONT_DU)
		r.custom_minimum_size = Vector2(WIDTH_DU, ROW_DU)
		var _e: int = r.pressed.connect(_on_row.bind(i))
		add_child(r)
		_rows.append(r)
	_layout()


func set_profile(p: UiScale.Profile) -> void:
	profile = p
	_layout()


func _layout() -> void:
	var n: int = AlertFeed.max_rows(profile)
	for i: int in _rows.size():
		_rows[i].position = Vector2(0.0, ROW_DU * float(i))
		_rows[i].size = Vector2(WIDTH_DU, ROW_DU)
		_rows[i].visible = i < n
	_filter.position = Vector2(0.0, ROW_DU * float(n))
	_filter.size = Vector2(WIDTH_DU, ROW_DU)
	_lanes.position = Vector2(0.0, ROW_DU * float(n + 1))


## Text of one row: the locale string, chatter arguments applied, then the coalesce count.
static func line(it: AlertItem) -> String:
	var s: String = TranslationServer.translate(it.text_id)
	if not it.args.is_empty():
		s = s.format(it.args)
	return s if it.count <= 1 else "%s %s" % [s, it.suffix()]


func refresh(now_s: float) -> void:
	feed.expire(now_s)
	_shown = feed.rows(now_s, AlertFeed.max_rows(profile))
	for i: int in _rows.size():
		_rows[i].visible = i < _shown.size() and i < AlertFeed.max_rows(profile)
		if _rows[i].visible:
			_rows[i].text = line(_shown[i])
	var b: AlertItem = feed.banner(now_s)
	_banner.visible = b != null
	if b != null:
		_banner.text = line(b)


func _on_row(i: int) -> void:
	if i < _shown.size():
		jump_requested.emit(_shown[i])


func _on_lane(on: bool, lane: StringName) -> void:
	if on == feed.is_hidden(lane):
		var _t: bool = feed.toggle_lane(lane)
