class_name SfxDef
extends RefCounted
## One sound def row of `content/defs/sfx.json` (07 s8.1; presentation data, excluded from the content hash).

const PRIORITY_MIN: int = 0
const PRIORITY_MAX: int = 9

var id: StringName = &""
var files: PackedStringArray = PackedStringArray()
var bus: StringName = &"SFX_World"
var priority: int = 5
var max_instances: int = 4
var cooldown_ms: int = 0
var pitch_jitter: float = 0.0
var loop: bool = false
var caption: String = ""


## Parses one row; returns null when `id` or `files` is missing or `priority` is outside 0..9.
static func from_dict(d: Dictionary) -> SfxDef:
	var sid: String = str(d.get("id", ""))
	var f: Variant = d.get("files", [])
	if sid.is_empty() or not (f is Array):
		return null
	var fa: Array = f
	var s: SfxDef = SfxDef.new()
	s.id = StringName(sid)
	for e: Variant in fa:
		var _a: bool = s.files.push_back(str(e))
	s.bus = StringName(str(d.get("bus", "SFX_World")))
	s.priority = roundi(Def.num(d.get("priority", 5)))
	if s.priority < PRIORITY_MIN or s.priority > PRIORITY_MAX:
		return null
	s.max_instances = maxi(1, roundi(Def.num(d.get("max_instances", 4))))
	s.cooldown_ms = maxi(0, roundi(Def.num(d.get("cooldown_ms", 0))))
	s.pitch_jitter = maxf(0.0, Def.num(d.get("pitch_jitter", 0.0)))
	s.loop = Def.flag(d.get("loop", false))
	s.caption = str(d.get("caption", ""))
	return s
