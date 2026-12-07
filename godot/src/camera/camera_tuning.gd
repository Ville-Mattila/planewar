class_name CameraTuning extends RefCounted
## Typed reader of godot/content/ui/camera.json (R0 A-43, UX-02 record; provisional until UX-59). Presentation
## tuning, not a sim def: read with FileAccess + JSON, no ContentDB. Missing keys fall back to the caller's
## documented default, so a partial file (or none) still yields the 06 s5 spec values.

const PATH: String = "res://content/ui/camera.json"

var data: Dictionary = {}


static func load_file(path: String = PATH) -> CameraTuning:
	var t: CameraTuning = CameraTuning.new()
	if not FileAccess.file_exists(path):
		push_warning("CameraTuning: %s missing, spec defaults apply" % path)
		return t
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if raw is Dictionary:
		t.data = raw
	else:
		push_error("CameraTuning: %s did not parse" % path)
	return t


static func from_dict(d: Dictionary) -> CameraTuning:
	var t: CameraTuning = CameraTuning.new()
	t.data = d
	return t


## A top-level section ("chase", "orbit", ...) or a nested one ("chase/turret"); {} when absent.
func section(name: String) -> Dictionary:
	var cur: Dictionary = data
	for part: String in name.split("/"):
		var v: Variant = cur.get(part, {})
		if not (v is Dictionary):
			return {}
		cur = v
	return cur


func num(sec: String, key: String, fallback: float) -> float:
	return as_num(section(sec), key, fallback)


static func as_num(d: Dictionary, key: String, fallback: float) -> float:
	var v: Variant = d.get(key, null)
	if v is float:
		var f: float = v
		return f
	if v is int:
		var i: int = v
		return float(i)
	return fallback


static func as_flag(d: Dictionary, key: String, fallback: bool) -> bool:
	var v: Variant = d.get(key, null)
	if v is bool:
		var b: bool = v
		return b
	return fallback


## Chase D0 (R0 A-177): the ship def's presentation.camera.chase_distance_m when present and > 0, else
## `fallback` (camera.json chase.distance_m). `presentation` is the def's raw presentation block
## (PresentationDef.raw), passed by the caller so the camera lane never reads content types.
static func chase_distance(presentation: Dictionary, fallback: float) -> float:
	var cam: Variant = presentation.get("camera", null)
	if cam is Dictionary:
		var cd: Dictionary = cam
		var d0: float = as_num(cd, "chase_distance_m", -1.0)
		if d0 > 0.0:
			return d0
	return fallback
