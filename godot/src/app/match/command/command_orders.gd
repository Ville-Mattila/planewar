class_name CommandOrders extends RefCounted
## APP-05 (06 s7.2): turns the selection plus a point into Commands through `OrderResolver`, submits them through the
## controller, remembers rally points (SimView has none) and says why when nothing went out. `say` takes a translated line.

const PADS: PackedStringArray = ["pad", "hangar", "core", "outpost"]
const RELAY: StringName = &"relay_station"
const ICE: StringName = &"ice_extractor"
const TOWER: StringName = &"tower"

var controller: MatchController = null
var picker: CommandPicker = null
var rules: OrderClassRules = null
var say: Callable = Callable()
var rally: Dictionary[int, Vector3] = {}   ## factory id -> the rally point set here
var sent: int = 0                          ## Commands accepted (tests, feedback)


func _init() -> void:
	rules = OrderClassRules.from_content()


## The def name of an entity, `tower` for every tower (the key of order_rules.json).
func class_key(id: int) -> StringName:
	var def: int = controller.view().def_id(id)
	var s: StructureDef = ContentDB.structure(def) if DefRanges.kind_of(def) == DefRanges.K_STRUCTURE else null
	if s != null and s.is_tower():
		return TOWER
	return def_name(def)


static func def_name(def: int) -> StringName:
	for k: StringName in ContentDB.content_set().entity_index:
		if ContentDB.content_set().entity_index[k] == def:
			return k
	return &""


## What the cursor is on (06 s7.2 table): `id` = the picked entity or 0, `ground` = the terrain point.
func classify(id: int, ground: Vector3) -> OrderResolver.Target:
	var v: SimView = controller.view()
	if id == 0:
		return OrderResolver.Target.ORE_FIELD if _ore_field(ground) else OrderResolver.Target.GROUND
	if v.wrecks().has(id):
		return OrderResolver.Target.WRECK
	var key: StringName = def_name(v.def_id(id))
	if key == RELAY and (v.team(id) < 0 or v.team(id) == picker.team()):
		return OrderResolver.Target.RELAY_STATION
	if v.team(id) < 0:
		return OrderResolver.Target.NEUTRAL
	if v.team(id) != picker.team():
		return OrderResolver.Target.ENEMY
	if DefRanges.kind_of(v.def_id(id)) != DefRanges.K_STRUCTURE:
		return OrderResolver.Target.FRIENDLY_UNIT
	if PADS.has(String(key)):
		return OrderResolver.Target.FRIENDLY_PAD
	return OrderResolver.Target.ICE_EXTRACTOR if key == ICE else OrderResolver.Target.FRIENDLY_STRUCTURE


## Right-click / X: the context order (or rally) for `ids` at screen `pos`. False when nothing was sent.
func context(ids: PackedInt32Array, pos: Vector2, queue: bool) -> bool:
	var target: int = picker.pick(pos)
	var ground: Vector3 = picker.ground_at(pos)
	if ids.has(target) and ids.size() == 1:
		target = 0                                   # a click on the unit itself is a move to that spot
	if target == 0 and ground == Vector3.ZERO:
		_tell(&"ui.cmd.no_ground")
		return false
	var classes: Array[StringName] = []
	for id: int in ids:
		classes.append(class_key(id))
	var at: Vector3 = ground if target == 0 else controller.view().pos(target)
	var cmds: Array[Command] = OrderResolver.resolve(controller.local_slot(), rules, classify(target, ground), target, at, ids, classes, queue)
	if cmds.is_empty():
		_tell(&"ui.cmd.order_none")
		return false
	for c: Command in cmds:
		if c.kind == Command.Kind.SET_RALLY:
			if _submit(c):
				rally[c.target] = at
				_tell(&"ui.cmd.rally_set")
		else:
			var _s: bool = _submit(c)
	return true


## HOLD for the selection (order menu).
func hold(ids: PackedInt32Array) -> bool:
	return _spec_order(ids, OrderSpec.Kind.HOLD, 0)


## RETURN each unit to its nearest friendly pad (order menu).
func return_home(ids: PackedInt32Array) -> bool:
	var v: SimView = controller.view()
	var any: bool = false
	for id: int in ids:
		var pad: int = v.nearest_friendly_pad(id)
		if pad > 0 and rules.allows(OrderSpec.Kind.RETURN, class_key(id)):
			any = _submit(Command.order(controller.local_slot(), PackedInt32Array([id]),
					OrderSpec.make(OrderSpec.Kind.RETURN, pad, Vector3.ZERO, 0))) or any
	if not any:
		_tell(&"ui.cmd.order_none")
	return any


func _spec_order(ids: PackedInt32Array, kind: OrderSpec.Kind, target: int) -> bool:
	var allowed: PackedInt32Array = PackedInt32Array()
	for id: int in ids:
		if rules.allows(kind, class_key(id)):
			var _a: bool = allowed.append(id)
	if allowed.is_empty():
		_tell(&"ui.cmd.order_none")
		return false
	var any: bool = false
	for i: int in range(0, allowed.size(), OrderSpec.WIRE_MAX_IDS):
		any = _submit(Command.order(controller.local_slot(), allowed.slice(i, i + OrderSpec.WIRE_MAX_IDS),
				OrderSpec.make(kind, target, Vector3.ZERO, 0))) or any
	return any


func _submit(c: Command) -> bool:
	var r: CommandResult = controller.submit(c)
	if r.code == CommandResult.Code.ACCEPTED:
		sent += 1
		return true
	_say(refusal(r.code))
	return false


## The reason line of a refused Command.
static func refusal(code: CommandResult.Code) -> String:
	var code_name: String = CommandResult.Code.keys()[code]
	var key: StringName = StringName("ui.cmd.reject.%s" % code_name.to_lower().trim_prefix("rejected_"))
	return TranslationServer.translate(key)


## Offline only (NetSimView has no field list): a ground click inside an Ore Field means "harvest here".
func _ore_field(ground: Vector3) -> bool:
	var local: LocalSimView = controller.view() as LocalSimView
	if local == null or local.fields == null:
		return false
	var dir: Vector3 = ground.normalized()
	for i: int in local.fields.dirs.size():
		if Sphere.great_circle(dir, local.fields.dirs[i]) <= local.fields.radius_m[i]:
			return true
	return false


func _tell(key: StringName) -> void:
	_say(TranslationServer.translate(key))


func _say(text: String) -> void:
	if say.is_valid():
		say.call(text)
