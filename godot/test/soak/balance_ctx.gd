class_name BalanceCtx
extends RefCounted
## GD-24: the shared, read-only context of one probed match: the world, the content, the match setup, the AI driver and
## the id -> BalanceEntity roster. Nothing here writes the sim.

var world: SimWorld
var content: ContentSet
var setup: MatchSetup
var ai: AiDriver
var hz: int = 30
var tick: int = 0
var defs: WorldDefs             ## the probe's own, resolved per slot: the world keeps its private

var _names: Dictionary = {}     ## def_id -> StringName
var _entities: Dictionary = {}  ## EntityId -> BalanceEntity


func _init(p_world: SimWorld, p_content: ContentSet, p_setup: MatchSetup, p_ai: AiDriver) -> void:
	world = p_world
	content = p_content
	setup = p_setup
	ai = p_ai
	hz = maxi(p_content.rules.tick_hz, 1)
	defs = WorldDefs.new(content)
	for m: MatchSlot in setup.slots:
		var _ok: bool = defs.resolve(m.slot, m.doctrine)
	for name_key: StringName in content.entity_index:
		var def: int = content.entity_index[name_key]
		_names[def] = name_key
	var st: EntityStore = world.store()
	for list: PackedInt32Array in [st.ships, st.ground, st.structures, st.wrecks]:
		for s: int in list:
			var _e: BalanceEntity = register(st.id_of(s), st.def_id[s], st.team[s])


func def_name(def_id: int) -> StringName:
	var n: StringName = _names.get(def_id, &"")
	return n


## The roster entry of `id`, made now if it is new: owner and kind from the store while the id lives, else from the def.
func register(id: int, def_id: int, team: int) -> BalanceEntity:
	var e: BalanceEntity = entity(id)
	if e != null:
		return e
	e = BalanceEntity.new()
	e.id = id
	e.def_id = def_id
	e.def_name = def_name(def_id)
	e.team = team
	e.born_tick = tick
	var st: EntityStore = world.store()
	if st.alive(id):
		var s: int = EntityId.slot(id)
		e.kind = st.kind[s]
		e.owner = st.owner[s] if st.owner[s] < PlayerTable.SLOTS else -1
		e.born_tick = st.spawn_tick[s]
	else:
		match DefRanges.kind_of(def_id):
			DefRanges.K_SHIP:
				e.kind = EntityStore.K_SHIP
			DefRanges.K_GROUND:
				e.kind = EntityStore.K_GROUND
			DefRanges.K_STRUCTURE:
				e.kind = EntityStore.K_STRUCTURE
	_entities[id] = e
	return e


func entity(id: int) -> BalanceEntity:
	var e: BalanceEntity = _entities.get(id)
	return e


## Doctrine-resolved weapon `weapon_id` of player `owner`; null for none.
func weapon(owner: int, weapon_id: StringName) -> WeaponDef:
	var i: int = content.weapon_index.get(weapon_id, -1)
	return defs.resolved(owner).weapon(i) if i >= 0 else null


func seconds(t: int) -> float:
	return snappedf(float(t) / float(hz), 0.1)
