class_name MissionSnapshot extends RefCounted
## What the runtime remembers about live entities between ticks (GD-29). A DEATH event names an id that the view no longer
## answers for, so def, owner and team are read from the previous tick's snapshot. Built only from `SimView` accessors:
## the union of every mission team's `visible_ids` (a team always sees its own units) plus the ship and structure lists.

## id -> Vector3i(def_id, owner, team)
var info: Dictionary = {}
## id -> possessing slot, only for possessed ids
var poss: Dictionary = {}
## id -> cargo, only for ids that carry any
var cargo: Dictionary = {}
var prev_cargo: Dictionary = {}
var ids: PackedInt32Array = PackedInt32Array()


func refresh(view: SimView, teams: PackedInt32Array) -> void:
	var swap: Dictionary = prev_cargo
	prev_cargo = cargo
	cargo = swap
	info.clear()
	poss.clear()
	cargo.clear()
	var _r: int = ids.resize(0)
	for t: int in teams:
		_add_all(view, view.visible_ids(t))
	_add_all(view, view.ships())
	_add_all(view, view.structures())


func _add_all(view: SimView, list: PackedInt32Array) -> void:
	for id: int in list:
		if info.has(id) or not view.alive(id):
			continue
		info[id] = Vector3i(view.def_id(id), view.owner(id), view.team(id))
		var _a: bool = ids.append(id)
		var p: int = view.possessor(id)
		if p >= 0:
			poss[id] = p
		var c: float = view.cargo(id)
		if c > 0.0:
			cargo[id] = c


func has(id: int) -> bool:
	return info.has(id)


## Def id of `id` as of the last refresh, -1 unknown.
func def_of(id: int) -> int:
	return _field(id, 0)


func owner_of(id: int) -> int:
	return _field(id, 1)


func team_of(id: int) -> int:
	return _field(id, 2)


func possessor_of(id: int) -> int:
	var p: int = poss.get(id, -1)
	return p


## Live entities matching `def_id` (< 0 any), `team` (< 0 any) and `owner` (< 0 any).
func count(def_id: int, team: int, owner: int) -> int:
	var n: int = 0
	for id: int in ids:
		var v: Vector3i = info[id]
		if (def_id < 0 or v.x == def_id) and (owner < 0 or v.y == owner) and (team < 0 or v.z == team):
			n += 1
	return n


func _field(id: int, axis: int) -> int:
	if not info.has(id):
		return -1
	var v: Vector3i = info[id]
	return v[axis]
