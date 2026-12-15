class_name TouchLayout extends RefCounted
## Pure maths of the touch layout editor (06 s4.3, A11Y-05/06, UX-28). A layout is a plain Dictionary stored in the
## `touch_layout` setting: {"mirror": bool, "controls": {id: {"dx", "dy", "scale", "opacity"}}}. Offsets are du from
## the s4.3 default position in the unmirrored layout; the left-handed mirror flips x about the middle of the safe rect.
## Numbers (sizes, limits, defaults) come from content/ui/touch_layout.json.

const PATH: String = "res://content/ui/touch_layout.json"

static var _data: Dictionary = {}


static func _load() -> Dictionary:
	if _data.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
		var d: Dictionary = {}
		if parsed is Dictionary:
			d = parsed
		_data = d
	return _data


static func param(key: String) -> float:
	return SettingsDefs.num(_load().get(key, 0.0))


static func ref_size() -> Vector2:
	return Vector2(param("ref_w_du"), param("ref_h_du"))


static func control_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for c: Variant in _list():
		if c is Dictionary:
			var d: Dictionary = c
			out.append(StringName(str(d.get("id", ""))))
	return out


static func _list() -> Array:
	return SettingsDefs.list(_load().get("controls", []))


static func def_of(id: StringName) -> Dictionary:
	for c: Variant in _list():
		if c is Dictionary:
			var d: Dictionary = c
			if str(d.get("id", "")) == String(id):
				return d
	return {}


static func _num(d: Dictionary, key: String, fallback: float) -> float:
	return SettingsDefs.num(d.get(key, fallback), fallback)


static func default_layout() -> Dictionary:
	return {"mirror": false, "controls": {}}


## A layout with only known ids and every value clamped to the editor limits; anything malformed reads as default.
static func sanitize(layout: Variant) -> Dictionary:
	var out: Dictionary = default_layout()
	if not layout is Dictionary:
		return out
	var src: Dictionary = layout
	var mirror: Variant = src.get("mirror", false)
	out["mirror"] = mirror if mirror is bool else false
	var cs: Variant = src.get("controls", {})
	var dst: Dictionary = {}
	if cs is Dictionary:
		var src_c: Dictionary = cs
		for id: StringName in control_ids():
			var raw: Variant = src_c.get(String(id), null)
			if raw is Dictionary:
				var r: Dictionary = raw
				dst[String(id)] = {
					"dx": clampf(_num(r, "dx", 0.0), -ref_size().x, ref_size().x),
					"dy": clampf(_num(r, "dy", 0.0), -ref_size().y, ref_size().y),
					"scale": clampf(_num(r, "scale", 1.0), param("scale_min"), param("scale_max")),
					"opacity": clampf(_num(r, "opacity", 1.0), param("opacity_min"), param("opacity_max")),
				}
	out["controls"] = dst
	return out


static func is_mirrored(layout: Dictionary) -> bool:
	return SettingsDefs.flag(layout.get("mirror", false))


static func _entry(layout: Dictionary, id: StringName) -> Dictionary:
	var cs: Variant = layout.get("controls", {})
	if cs is Dictionary:
		var c: Dictionary = cs
		var e: Variant = c.get(String(id), null)
		if e is Dictionary:
			return e
	return {"dx": 0.0, "dy": 0.0, "scale": 1.0, "opacity": 1.0}


static func scale_of(layout: Dictionary, id: StringName) -> float:
	return clampf(_num(_entry(layout, id), "scale", 1.0), param("scale_min"), param("scale_max"))


static func opacity_of(layout: Dictionary, id: StringName) -> float:
	return clampf(_num(_entry(layout, id), "opacity", 1.0), param("opacity_min"), param("opacity_max"))


static func offset_of(layout: Dictionary, id: StringName) -> Vector2:
	var e: Dictionary = _entry(layout, id)
	return Vector2(_num(e, "dx", 0.0), _num(e, "dy", 0.0))


## Drawn size in du: the s4.3 size times the scale, never below 44 du (A11Y-05) or 64 du for a primary control.
static func size_of(layout: Dictionary, id: StringName) -> Vector2:
	var d: Dictionary = def_of(id)
	var floor_du: float = param("min_primary_du") if SettingsDefs.flag(d.get("primary", false)) else param("min_target_du")
	var s: float = scale_of(layout, id)
	var w: float = _num(d, "w", 0.0)
	var h: float = _num(d, "h", 0.0)
	return Vector2(maxf(w * s, minf(w, floor_du)), maxf(h * s, minf(h, floor_du)))


## The s4.3 default centre in the reference rect (before offset and mirror).
static func default_center(id: StringName) -> Vector2:
	var d: Dictionary = def_of(id)
	var ref: Vector2 = ref_size()
	var cx: float = _num(d, "cx", 0.0)
	var cy: float = _num(d, "cy", 0.0)
	var x: float = cx if str(d.get("anchor", "bl")) == "bl" else ref.x + cx
	return Vector2(x, ref.y + cy)


## Centre in the reference rect after offset and the left-handed mirror.
static func center_of(layout: Dictionary, id: StringName) -> Vector2:
	var c: Vector2 = default_center(id) + offset_of(layout, id)
	if is_mirrored(layout):
		c.x = ref_size().x - c.x
	return c


static func rect_of(layout: Dictionary, id: StringName) -> Rect2:
	var s: Vector2 = size_of(layout, id)
	return Rect2(center_of(layout, id) - s * 0.5, s)


## Controls whose centre is right of the middle of the safe rect (the 06 s4.3 hard lint counts at most 7).
static func right_half_count(layout: Dictionary) -> int:
	var n: int = 0
	for id: StringName in control_ids():
		if center_of(layout, id).x > ref_size().x * 0.5:
			n += 1
	return n


## Id pairs closer than min_gap_du (overlap included); the editor flags them, the layout still saves.
static func spacing_violations(layout: Dictionary) -> Array[PackedStringArray]:
	var out: Array[PackedStringArray] = []
	var ids: Array[StringName] = control_ids()
	var gap: float = param("min_gap_du")
	for i: int in ids.size():
		for j: int in range(i + 1, ids.size()):
			var a: Rect2 = rect_of(layout, ids[i]).grow(gap * 0.5)
			var b: Rect2 = rect_of(layout, ids[j]).grow(gap * 0.5)
			if a.intersects(b):
				out.append(PackedStringArray([String(ids[i]), String(ids[j])]))
	return out


static func _with(layout: Dictionary, id: StringName, key: String, value: float) -> Dictionary:
	var out: Dictionary = sanitize(layout)
	var cs: Dictionary = out["controls"]
	var e: Dictionary = _entry(out, id).duplicate()
	e[key] = value
	cs[String(id)] = e
	return sanitize(out)


static func with_scale(layout: Dictionary, id: StringName, s: float) -> Dictionary:
	return _with(layout, id, "scale", s)


static func with_opacity(layout: Dictionary, id: StringName, o: float) -> Dictionary:
	return _with(layout, id, "opacity", o)


static func with_mirror(layout: Dictionary, on: bool) -> Dictionary:
	var out: Dictionary = sanitize(layout)
	out["mirror"] = on
	return out


## Moves `id` by `delta` (screen du, so a mirrored layout moves with the finger). The rect stays inside the safe rect
## and a move that would put more than max_right_half centres on the right half is refused (layout unchanged).
static func moved(layout: Dictionary, id: StringName, delta: Vector2) -> Dictionary:
	var base: Dictionary = sanitize(layout)
	if not control_ids().has(id):
		return base
	var d: Vector2 = Vector2(-delta.x if is_mirrored(base) else delta.x, delta.y)
	var want: Vector2 = offset_of(base, id) + d
	var out: Dictionary = _with(base, id, "dx", want.x)
	out = _with(out, id, "dy", want.y)
	var r: Rect2 = rect_of(out, id)
	var fix: Vector2 = Vector2.ZERO
	var m: float = param("edge_margin_du")
	fix.x = m - r.position.x if r.position.x < m else (ref_size().x - m - r.end.x if r.end.x > ref_size().x - m else 0.0)
	fix.y = m - r.position.y if r.position.y < m else (ref_size().y - m - r.end.y if r.end.y > ref_size().y - m else 0.0)
	if fix != Vector2.ZERO:
		var fd: Vector2 = Vector2(-fix.x if is_mirrored(base) else fix.x, fix.y)
		var cur: Vector2 = offset_of(out, id)
		out = _with(out, id, "dx", cur.x + fd.x)
		out = _with(out, id, "dy", cur.y + fd.y)
	if right_half_count(out) > int(param("max_right_half")) and right_half_count(out) > right_half_count(base):
		return base
	return out
