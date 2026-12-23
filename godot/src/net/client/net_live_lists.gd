class_name NetLiveLists extends RefCounted
## Per-kind roster index lists (NetSimView.ships / structures / wrecks), rebuilt only when the roster's entity entries
## change, so a list read walks the entries of one kind and not all 1,536 indices. Ascending index order.

var ships: PackedInt32Array = PackedInt32Array()
var structures: PackedInt32Array = PackedInt32Array()
var wrecks: PackedInt32Array = PackedInt32Array()
var _revision: int = -1
var _defs: NetDefs = null


## Brings the lists up to date with `v`'s roster and defs.
func refresh(v: NetSimView) -> void:
	if _revision == v.roster.entity_revision and _defs == v.defs:
		return
	_revision = v.roster.entity_revision
	_defs = v.defs
	ships.clear()
	structures.clear()
	wrecks.clear()
	for i: int in Roster.ENTITY_SLOTS:
		if not v.roster.has(i):
			continue
		var k: int = v.defs.kind_of(v.roster.def_of(i), i)
		if k == NetSimView.K_SHIP:
			var _a: bool = ships.push_back(i)
		elif k == NetSimView.K_STRUCTURE:
			var _b: bool = structures.push_back(i)
		elif k == NetSimView.K_WRECK:
			var _c: bool = wrecks.push_back(i)


## The EntityIds of the live entries of `indices` (entries without a sampled state are skipped).
static func ids(v: NetSimView, indices: PackedInt32Array) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for i: int in indices:
		if v.pose.present(i):
			var _a: bool = out.push_back(v.id_at(i))
	return out
