class_name OnboardingText extends RefCounted
## Per-class prompt text (06 s12, s11): key ui.onboarding.<mission>.<step>.<class>, with {btn:<action>} resolved to the
## active binding's glyph label, {pad:<button id>} to a fixed pad button's label on the active set, and {done}/{total} to the
## step counter.

const _SUFFIX: Array[String] = ["touch", "gamepad", "pointer"]      ## InputClass.Kind order
const _BTN: String = "\\{(btn|pad):([a-z0-9_]+)\\}"


static func class_suffix(kind: int) -> String:
	return _SUFFIX[clampi(kind, 0, _SUFFIX.size() - 1)]


static func key(mission: StringName, step_id: StringName, kind: int) -> StringName:
	return StringName("ui.onboarding.%s.%s.%s" % [mission, step_id, class_suffix(kind)])


## `store` null = default bindings.
static func prompt(mission: StringName, step: OnboardingStep, have: int, kind: int, glyph_set: StringName,
		store: BindingStore) -> String:
	var s: String = TranslationServer.translate(key(mission, step.id, kind))
	var re: RegEx = RegEx.create_from_string(_BTN)
	for m: RegExMatch in re.search_all(s):
		var label: String = ""
		if m.get_string(1) == "pad":
			label = Glyphs.pad_label(Glyphs.set_for_class(kind, glyph_set), Glyphs.button_from_id(m.get_string(2)))
		else:
			label = binding_label(kind, glyph_set, store, StringName(m.get_string(2)))
		s = s.replace(m.get_string(0), "[%s]" % label)
	return s.format({"done": mini(have, step.total), "total": step.total})


## Label of the first key / button bound to `action` in the class; touch names the on-screen button.
static func binding_label(kind: int, glyph_set: StringName, store: BindingStore, action: StringName) -> String:
	if kind == InputClass.Kind.TOUCH:
		return TranslationServer.translate(StringName("ui.remap.action.%s" % action))
	var bs: BindingStore = store if store != null else BindingStore.new()
	var device: StringName = BindingStore.PAD if kind == InputClass.Kind.GAMEPAD else BindingStore.KBM
	var set_name: StringName = Glyphs.set_for_class(kind, glyph_set)
	for code: int in bs.codes_of(device, action):
		if code > 0 or (device == BindingStore.PAD and code == JOY_BUTTON_A):
			return Glyphs.binding_label(set_name, device, code)
	return Glyphs.unbound_label()


## "Skip this step" for the class; the gamepad version names the hold button.
static func skip_text(kind: int, glyph_set: StringName) -> String:
	var s: String = TranslationServer.translate(StringName("ui.onboarding.skip.%s" % class_suffix(kind)))
	if kind != InputClass.Kind.GAMEPAD:
		return s
	return s.format({"btn": "[%s]" % Glyphs.pad_label(Glyphs.set_for_class(kind, glyph_set), skip_button())})


static func skip_button() -> int:
	return Glyphs.button_from_id(OnboardingBeats.text_of("skip_pad_button"))
