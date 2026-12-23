class_name ScriptMarks extends RefCounted
## The mission tags and the undrained pings of the campaign scripts (05 s7.10) and their S4 bytes, tags sorted by name.

var pings: Array[Dictionary] = []   ## undrained `{slot: int, ping: StringName, dir: Vector3}`
var _ids: Dictionary = {}           ## tag -> EntityId (0: a location only)
var _dirs: Dictionary = {}          ## tag -> unit direction


func set_tag(tag: StringName, id: int, dir: Vector3) -> void:
	_ids[tag] = id
	_dirs[tag] = dir.normalized()


func id_of(tag: StringName) -> int:
	return _ids.get(tag, 0)


## Unit direction of `tag`, ZERO when the mission has none.
func dir_of(tag: StringName) -> Vector3:
	var d: Vector3 = _dirs.get(tag, Vector3.ZERO)
	return d


func write(b: StreamPeerBuffer) -> void:
	var names: PackedStringArray = PackedStringArray()
	for tag: StringName in _ids:
		var _a: bool = names.push_back(String(tag))
	names.sort()
	b.put_u32(names.size())
	for n: String in names:
		_put_entry(b, n, id_of(StringName(n)), dir_of(StringName(n)))
	b.put_u32(pings.size())
	for p: Dictionary in pings:
		var slot: int = p["slot"]
		var at: Vector3 = p["dir"]
		_put_entry(b, str(p["ping"]), slot, at)


## Replaces the tags and appends the pings; false on truncated bytes.
func read(b: StreamPeerBuffer) -> bool:
	return _read_tags(b) and _read_pings(b)


static func _put_entry(b: StreamPeerBuffer, name: String, value: int, dir: Vector3) -> void:
	b.put_utf8_string(name)
	b.put_64(value)
	for c: int in 3:
		b.put_float(dir[c])


# [name, value, dir], empty when truncated.
static func _get_entry(b: StreamPeerBuffer) -> Array:
	if b.get_available_bytes() < 4:
		return []
	var name: String = b.get_utf8_string()
	if b.get_available_bytes() < 20:
		return []
	var value: int = b.get_64()
	return [name, value, Vector3(b.get_float(), b.get_float(), b.get_float())]   # arguments evaluate left to right


func _read_tags(b: StreamPeerBuffer) -> bool:
	_ids.clear()
	_dirs.clear()
	if b.get_available_bytes() < 4:
		return false
	for _i: int in b.get_u32():
		var e: Array = _get_entry(b)
		if e.is_empty():
			return false
		var tag: StringName = StringName(str(e[0]))
		_ids[tag] = e[1]
		_dirs[tag] = e[2]
	return true


func _read_pings(b: StreamPeerBuffer) -> bool:
	if b.get_available_bytes() < 4:
		return false
	for _i: int in b.get_u32():
		var e: Array = _get_entry(b)
		if e.is_empty():
			return false
		pings.append({"slot": e[1], "ping": StringName(str(e[0])), "dir": e[2]})
	return true
