class_name AgeGateScreen extends FlowScreen
## Age and language (06 s8 table `age_gate`: ENTRY, CONFIRM; 06 s9.5 "Age prompt"). One screen: Suomi / English, and
## the birth year typed into an empty field (starts unselected). Only the band leaves the screen (`confirmed`), never
## the year. UX-35 owns the month question for boundary years and the under-13 locks; this is the boot entry.

signal confirmed(band: StringName, locale_code: String)

const WIDTH_DU: float = 420.0   ## matches the main menu panel

enum State { ENTRY, CONFIRM }

var state: State = State.ENTRY
var band: AgeBand.Band = AgeBand.Band.ADULT
var now_year: int = Time.get_date_dict_from_system().year
var settings_path: String = ""
var _year: LineEdit
var _confirm: Button
var _lang: Dictionary[StringName, Button] = {}
var _box: VBoxContainer


func _ready() -> void:
	_box = ScreenKit.shell(self, WIDTH_DU)
	_box.add_child(ScreenKit.label(tr(&"ui.age.title"), int(ScreenParams.param("title_font_du"))))
	var row: HBoxContainer = ScreenKit.gap_row(self, HBoxContainer.new())
	_box.add_child(row)
	for code: StringName in [&"en", &"fi"]:
		var b: Button = ScreenKit.button(tr(StringName("ui.age.lang." + String(code))))
		ScreenKit.on(b.pressed, func() -> void: var _e: Error = choose_language(code))
		row.add_child(b)
		_lang[code] = b
	_box.add_child(ScreenKit.label(tr(&"ui.age.prompt")))
	_year = LineEdit.new()
	_year.placeholder_text = tr(&"ui.age.year_hint")
	_year.max_length = 4
	_year.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	ScreenKit.on(_year.text_changed, set_year_text)
	_box.add_child(_year)
	_confirm = ScreenKit.button(tr(&"ui.age.confirm"))
	_confirm.disabled = true
	ScreenKit.on(_confirm.pressed, confirm)
	_box.add_child(_confirm)


func initial_focus() -> Control:
	return _year


## Typing a valid year moves ENTRY -> CONFIRM and enables the button; anything else returns to ENTRY.
func set_year_text(text: String) -> void:
	var y: int = AgeBand.parse_year(text, now_year)
	state = State.CONFIRM if y >= 0 else State.ENTRY
	if y >= 0:
		band = AgeBand.band_for(y, now_year)
	if _confirm != null:
		_confirm.disabled = state != State.CONFIRM


func confirm() -> bool:
	if state != State.CONFIRM:
		return false
	confirmed.emit(AgeBand.name_of(band), TranslationServer.get_locale())
	return true


## Switches the UI language at once and stores the override (the choice lasts the session when storage is blocked).
func choose_language(code: StringName) -> Error:
	var _l: String = LocaleSelect.apply(String(code))
	var path: String = settings_path if not settings_path.is_empty() else Fmt.param_str("settings_path")
	return LocaleSelect.save_override(path, String(code))


func language_button(code: StringName) -> Button:
	return _lang.get(code)


func year_field() -> LineEdit:
	return _year


func confirm_button() -> Button:
	return _confirm
