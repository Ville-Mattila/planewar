class_name OnboardingBeats extends RefCounted
## The M1-M3 prompt beats and the tutorial acceptance table shared with GD-30 (UX-36, 06 s12, 02 s16.2), plus the prompt
## system's numbers. All from content/ui/onboarding.json.

const PATH: String = "res://content/ui/onboarding.json"

static var _data: Dictionary = {}


static func data() -> Dictionary:
	if _data.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
		if parsed is Dictionary:
			_data = parsed
	return _data


static func num(key: String) -> float:
	var v: Variant = data().get(key, 0.0)
	return v if v is float or v is int else 0.0


static func text_of(key: String) -> String:
	return str(data().get(key, ""))


static func mission_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for m: Variant in _list(data(), "missions"):
		var d: Dictionary = m
		out.append(StringName(str(d.get("id", ""))))
	return out


static func steps(mission: StringName) -> Array[OnboardingStep]:
	var out: Array[OnboardingStep] = []
	for row: Variant in _list(_mission(mission), "steps"):
		var d: Dictionary = row
		out.append(OnboardingStep.from_dict(d))
	return out


## The acceptance rows `{id, kind, params?, optional?, assist?}` of a mission; GD-30's mission JSON uses the same ids.
static func objectives(mission: StringName) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row: Variant in _list(_mission(mission), "objectives"):
		var d: Dictionary = row
		out.append(d.duplicate(true))
	return out


## Anchor as fractions of the view size; the centre for an unknown name.
static func anchor(name: StringName) -> Vector2:
	var table: Variant = data().get("anchors", {})
	if table is Dictionary:
		var all: Dictionary = table
		var a: Array = _list(all, String(name))
		if a.size() == 2:
			return Vector2(float(str(a[0])), float(str(a[1])))
	return Vector2(0.5, 0.5)


static func _mission(mission: StringName) -> Dictionary:
	for m: Variant in _list(data(), "missions"):
		var d: Dictionary = m
		if str(d.get("id", "")) == String(mission):
			return d
	return {}


static func _list(d: Dictionary, key: String) -> Array:
	var v: Variant = d.get(key, [])
	var out: Array = []
	if v is Array:
		out = v
	return out
