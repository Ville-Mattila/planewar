class_name ScriptedSimView extends SimView
## A hand-scripted SimView for campaign tests (GD-29): entities and team stock are plain data the test edits between ticks.
## Slot 0 is the player (team 0); slot 1 is the enemy (team 1).

var now: int = 0
var ents: Dictionary = {}              ## id -> { def, owner, team, pos, poss, cargo, order }
var stock: Dictionary = {}             ## team -> Vector3(ore, ice, power ratio)
var eliminated: Dictionary = {}        ## slot -> true


func add(id: int, def: int, owner: int, team_id: int, at: Vector3 = Vector3.ZERO) -> void:
	ents[id] = {"def": def, "owner": owner, "team": team_id, "pos": at, "poss": -1, "cargo": 0.0, "order": -1}


func set_field(id: int, key: String, v: Variant) -> void:
	var e: Dictionary = ents[id]
	e[key] = v


func kill(id: int) -> void:
	var _r: bool = ents.erase(id)


func alive(id: int) -> bool:
	return ents.has(id)


func pos(id: int) -> Vector3:
	return _field(id, "pos", Vector3.ZERO)


func def_id(id: int) -> int:
	return _field(id, "def", -1)


func owner(id: int) -> int:
	return _field(id, "owner", -1)


func team(id: int) -> int:
	return _field(id, "team", -1)


func possessor(id: int) -> int:
	return _field(id, "poss", -1)


func cargo(id: int) -> float:
	return _field(id, "cargo", 0.0)


func tick() -> int:
	return now


func ships() -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for id: int in ents:
		if def_id(id) < 256:
			var _a: bool = out.append(id)
	return out


func visible_ids(team_id: int) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for id: int in ents:
		if team(id) == team_id:
			var _a: bool = out.append(id)
	return out


func stockpile(team_id: int) -> Vector3:
	return stock.get(team_id, Vector3(0.0, 0.0, 1.0))


func order_head(id: int) -> OrderSpec:
	var k: int = _field(id, "order", -1)
	if k < 0:
		return null
	var o: OrderSpec = OrderSpec.new()
	o.kind = k as OrderSpec.Kind
	return o


func player_state(slot: int) -> PlayerStateView:
	var p: PlayerStateView = PlayerStateView.new()
	p.slot = slot
	p.team = slot
	p.eliminated = eliminated.has(slot)
	return p


func _field(id: int, key: String, fallback: Variant) -> Variant:
	if not ents.has(id):
		return fallback
	var e: Dictionary = ents[id]
	return e[key]
