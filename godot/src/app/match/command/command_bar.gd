class_name CommandBar extends Control
## APP-05: the minimal match bar: Ore, Ice, power, units against the cap and the match clock; the selection panel with
## POSSESS / ORDERS / CLEAR; one hint line saying what the controls do now; and the toast line for refusals and news.

signal possess_pressed
signal orders_pressed
signal clear_pressed

const TOAST_S: float = 4.0
const REFRESH_S: float = 0.25
const BOTTOM_DU: float = 12.0
const HINT_DU: float = 56.0
const TOAST_Y_DU: float = 72.0        ## under the compass tape, clear of the reticle
const FLIGHT_HINT_DU: float = 120.0    ## in flight the hint sits under the news: the bottom is the instruments'
const PERCENT: float = 100.0

var resources: Label = null
var info: Label = null
var hint: Label = null
var toast_label: Label = null
var panel: PanelContainer = null
var possess_button: Button = null
var orders_button: Button = null
var clear_button: Button = null
var toasts: int = 0
var refusal_label: Label = null
var refusals: int = 0                 ## refusals told

var _refusal: String = ""
var _refusal_n: int = 0
var _refusal_left: float = 0.0
var _flying: bool = false
var _top: PanelContainer = null
var _toast_left: float = 0.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


func _ready() -> void:
	_top = PanelContainer.new()
	_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	resources = ScreenKit.label("")
	resources.autowrap_mode = TextServer.AUTOWRAP_OFF
	_top.add_child(resources)
	add_child(_top)
	panel = PanelContainer.new()
	panel.visible = false
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 8)
	panel.add_child(row)
	info = ScreenKit.label("")
	info.autowrap_mode = TextServer.AUTOWRAP_OFF
	row.add_child(info)
	possess_button = _button(row, &"ui.cmd.bar.possess", possess_pressed)
	orders_button = _button(row, &"ui.cmd.bar.orders", orders_pressed)
	clear_button = _button(row, &"ui.cmd.bar.clear", clear_pressed)
	add_child(panel)
	hint = _line(UiTokens.UI_TEXT_DIM)
	toast_label = _line(UiTokens.UI_WARN)
	toast_label.visible = false
	refusal_label = _line(UiTokens.UI_DANGER)
	refusal_label.visible = false


func _button(row: HBoxContainer, key: StringName, sig: Signal) -> Button:
	var b: Button = ScreenKit.button(tr(key))
	b.focus_mode = Control.FOCUS_NONE
	ScreenKit.on(b.pressed, sig.emit)
	row.add_child(b)
	return b


func _line(col: Color) -> Label:
	var l: Label = ScreenKit.label("", 0, col)
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_constant_override(&"outline_size", 4)
	l.add_theme_color_override(&"font_outline_color", UiTokens.UI_BG_0)
	add_child(l)
	return l


## A short message in the middle of the screen; a newer one replaces it.
func say(text: String) -> void:
	toast_label.text = text
	toast_label.visible = true
	_toast_left = TOAST_S
	toasts += 1


## Why a command did not happen. Its own line, so no later news hides it; the same reason again is counted.
func refuse(text: String) -> void:
	_refusal_n = _refusal_n + 1 if _refusal_left > 0.0 and text == _refusal else 1
	_refusal = text
	_refusal_left = TOAST_S
	refusal_label.text = text if _refusal_n == 1 else "%s (x%d)" % [text, _refusal_n]
	refusal_label.visible = true
	refusals += 1


## `hint_key` = a locale key of the line for what can be done now, &"" for none.
func set_hint(text: String) -> void:
	hint.text = text


func set_resources(v: SimView, team: int, player: int) -> void:
	var ts: TeamStateView = v.team_state(team)
	if ts == null:
		return
	var power: int = 100 if ts.power_demand <= 0.0 else mini(100, roundi(ts.power_supply / ts.power_demand * PERCENT))
	resources.text = tr(&"ui.cmd.resources").format({"ore": ts.ore, "ice": ts.ice, "power": power,
			"units": v.unit_count(player), "cap": ts.unit_cap, "clock": Fmt.duration(int(v.match_clock_s()))})
	resources.add_theme_color_override(&"font_color", UiTokens.UI_WARN if power < 100 else UiTokens.UI_TEXT)


## The selection panel; `text` empty hides it. `can_possess` greys POSSESS.
func set_selection(text: String, can_possess: bool) -> void:
	panel.visible = text != ""
	info.text = text
	possess_button.disabled = not can_possess


## 4 Hz: resources, the selection panel and the hint line.
func refresh(cmd: MatchCommandHost) -> void:
	var controller: MatchController = cmd.controller
	var v: SimView = controller.view()
	set_resources(v, cmd.picker.team(), controller.local_slot())
	var selection: SelectionSet = cmd.selection
	var text: String = ""
	var can: bool = false
	if selection.size() == 1 and v.alive(selection.ids()[0]):
		var id: int = selection.ids()[0]
		text = tr(&"ui.cmd.selected_one").format({"name": cmd.selecting.entity_name(id), "hp": roundi(v.hp01(id) * PERCENT)})
		can = (v.flags(id) & EntityStore.F_POSSESSABLE) != 0 or DefRanges.kind_of(v.def_id(id)) != DefRanges.K_STRUCTURE
	elif selection.size() > 1:
		text = tr(&"ui.cmd.selected_many").format({"n": selection.size()})
	set_selection(text if controller.possessed_id == 0 else "", can)
	var watching: bool = cmd.spectating()
	possess_button.visible = not watching and controller.router.input_class() != InputClass.Kind.TOUCH   # touch: UX-06
	orders_button.visible = not watching
	possess_button.text = CommandContext.words(controller, "ui.cmd.bar.possess")
	orders_button.text = CommandContext.words(controller, "ui.cmd.bar.orders")
	clear_button.text = CommandContext.words(controller, "ui.cmd.bar.clear")
	set_hint(hint_text(cmd))


## What can be done now, in one line, in the words of the active device.
func hint_text(cmd: MatchCommandHost) -> String:
	var kind: int = cmd.controller.router.input_class()
	if kind == InputClass.Kind.TOUCH or cmd.spectating():
		return ""
	if cmd.controller.possessed_id != 0:
		if cmd.cursor.want and cmd.cursor.needs_click:
			return tr(&"ui.cmd.capture")
		return CommandContext.words(cmd.controller, "ui.cmd.hint.flying")
	var pad: String = "_pad" if kind == InputClass.Kind.GAMEPAD else ""
	var state: String = "idle"
	if cmd.build.is_placing():
		state = "place"
	elif cmd.radial.is_open:
		state = "menu"
	elif cmd.selection.size() > 0:
		state = "selected"
	return tr(StringName("ui.cmd.hint.%s%s" % [state, pad]))


## UX-42 (R0 A-204): a player who only watches is shown no economy figures.
func set_economy_shown(on: bool) -> void:
	_top.visible = on


## The selection panel hides while the player flies; resources, toasts and the hint line stay.
func set_command_shown(on: bool) -> void:
	_flying = not on
	if not on:
		panel.visible = false


func _process(delta: float) -> void:
	if _toast_left > 0.0:
		_toast_left -= delta
		toast_label.visible = _toast_left > 0.0
	panel.reset_size()
	panel.position = Vector2((size.x - panel.size.x) * 0.5, size.y - panel.size.y - BOTTOM_DU - HINT_DU)
	hint.size = Vector2(size.x, hint.get_minimum_size().y)
	hint.position = Vector2(0.0, FLIGHT_HINT_DU if _flying else size.y - HINT_DU)
	toast_label.size = Vector2(size.x, toast_label.get_minimum_size().y)
	toast_label.position = Vector2(0.0, TOAST_Y_DU)
	if _refusal_left > 0.0:
		_refusal_left -= delta
		refusal_label.visible = _refusal_left > 0.0
	refusal_label.size = Vector2(size.x, refusal_label.get_minimum_size().y)
	refusal_label.position = Vector2(0.0, TOAST_Y_DU + toast_label.size.y)
