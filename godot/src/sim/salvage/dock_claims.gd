class_name DockClaims extends RefCounted
## W12 helpers of `Salvage` (GD-55, A-164 / A-165), split out to keep salvage.gd under the file cap: the held-DOCK latch clear
## rule, the free-wreck pick through `Assist.dock_pick`, and the saved-array range check. No state beyond the pick scratch.

var _ids: PackedInt64Array = PackedInt64Array()        ## scratch: free wreck ids of one pick
var _pos: PackedVector3Array = PackedVector3Array()


## A-164: drops `latch[p]` when player p no longer possesses that ship, it is gone, or its entity slot does not hold DOCK.
func clear_latches(latch: PackedInt64Array, players: PlayerTable, store: EntityStore, inputs: InputSlots) -> void:
	for p: int in latch.size():
		var sid: int = latch[p]
		if sid != 0 and not (players.possessed[p] == sid and store.alive(sid) and EntityId.slot(sid) < InputSlots.ENTITY_SLOTS
				and (inputs.e_buttons[EntityId.slot(sid)] & PilotInput.DOCK) != 0):
			latch[p] = 0


## A-165: the nearest free (not TETHERED) wreck id within `reach_m` of hauler slot `h`, lowest slot on a tie, 0 none.
func pick(store: EntityStore, h: int, reach_m: float) -> int:
	var _n: int = _ids.resize(0) | _pos.resize(0)
	for w: int in store.wrecks:
		if (store.flags[w] & EntityStore.F_TETHERED) == 0:
			var _a: bool = _ids.push_back(store.id_of(w))
			_a = _pos.push_back(store.pos[w])
	return Assist.dock_pick(store.pos[h], _ids, _pos, reach_m)


## S4 range check of the 8 latch ids (EntityIds are non-negative int31).
static func latch_ok(latch: PackedInt64Array) -> bool:
	if latch.size() != PlayerTable.SLOTS:
		return false
	for id: int in latch:
		if id < 0 or id > 0x7FFFFFFF:
			return false
	return true
