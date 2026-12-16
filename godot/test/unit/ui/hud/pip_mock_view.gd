class_name PipMockView extends SimView
## Test double: ids with team, kind and position, `hidden` ids are not visible to any team (UX-15).

var _pos: Dictionary = {}
var _team: Dictionary = {}
var _kind: Dictionary = {}
var hidden: Dictionary = {}
var last_mask: int = 0


func add(id: int, team_id: int, kind: int, p: Vector3) -> void:
	_pos[id] = p
	_team[id] = team_id
	_kind[id] = kind


func alive(id: int) -> bool:
	return _pos.has(id)


func pos(id: int) -> Vector3:
	return _pos.get(id, Vector3.ZERO)


func team(id: int) -> int:
	return _team.get(id, -1)


func def_kind(id: int) -> int:
	return _kind.get(id, -1)


func visible_to(_team_id: int, id: int) -> bool:
	return not hidden.has(id)


func ids_near(p: Vector3, radius: float, mask: int) -> PackedInt32Array:
	last_mask = mask
	var out: PackedInt32Array = PackedInt32Array()
	for id: int in _pos:
		if (_pos[id] as Vector3).distance_to(p) <= radius:
			var _a: bool = out.append(id)
	return out
