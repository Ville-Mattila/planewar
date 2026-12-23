class_name OnboardingStep extends RefCounted
## One prompt step of a tutorial mission (06 s12, UX-36), read from content/ui/onboarding.json.

var id: StringName = &""
var done_on: StringName = &""       ## "objective:<id>" (latched) or "input:", "client:", "event:" (counted while current)
var icon: String = ""               ## UiIcons atlas id, drawn first (glyph first)
var anchor: StringName = &""        ## what the arrow / ghost hand points at (onboarding.json anchors)
var count: int = 1                  ## reached when the signal has been seen (or the objective ratio covers) this many of `total`
var total: int = 1
var pitch_probe: bool = false       ## the first strong pitch input completes it and may switch invert on
var needs_tower: bool = false       ## only doable from a tower: the "possess" beat shows while the player is in none


static func from_dict(d: Dictionary) -> OnboardingStep:
	var s: OnboardingStep = OnboardingStep.new()
	s.id = StringName(str(d.get("id", "")))
	s.done_on = StringName(str(d.get("done_on", "")))
	s.icon = str(d.get("icon", ""))
	s.anchor = StringName(str(d.get("anchor", "")))
	s.count = roundi(float(str(d.get("count", 1))))
	s.total = maxi(s.count, roundi(float(str(d.get("total", s.count)))))
	s.pitch_probe = d.get("pitch_probe", false) == true
	s.needs_tower = d.get("needs_tower", false) == true
	return s


## The objective id of an "objective:<id>" step, &"" for the other kinds.
func objective_id() -> StringName:
	var t: String = String(done_on)
	return StringName(t.trim_prefix("objective:")) if t.begins_with("objective:") else &""
