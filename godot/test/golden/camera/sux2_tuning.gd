class_name Sux2Tuning extends RefCounted
## UX-02 (S-UX-2) harness: typed reader of godot/content/ui/camera.json for the spike rig. Not shipped
## (export filters exclude test/**); the production reader is UX-11's (R0 A-43).

const PATH: String = "res://content/ui/camera.json"

var data: Dictionary = {}


static func load_file(path: String = PATH) -> Sux2Tuning:
	var t: Sux2Tuning = Sux2Tuning.new()
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if raw is Dictionary:
		t.data = raw
	else:
		push_error("Sux2Tuning: %s did not parse" % path)
	return t


func section(name: String) -> Dictionary:
	var v: Variant = data.get(name, {})
	if v is Dictionary:
		return v
	return {}


func num(sec: String, key: String) -> float:
	return as_num(section(sec), key)


func flag(sec: String, key: String) -> bool:
	return as_flag(section(sec), key)


static func as_flag(d: Dictionary, key: String) -> bool:
	var v: Variant = d.get(key, false)
	if v is bool:
		var b: bool = v
		return b
	return false


static func as_num(d: Dictionary, key: String) -> float:
	var v: Variant = d.get(key, null)
	if v is float:
		var f: float = v
		return f
	if v is int:
		var i: int = v
		return float(i)
	push_error("Sux2Tuning: missing number %s" % key)
	return 0.0
