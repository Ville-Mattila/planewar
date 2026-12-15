class_name Ai26Kit extends RefCounted
## AI-26 fixtures: the production manager of a shipped driver (`AiSession.make`, `Ai27Kit`), a roster of the test's own
## (every arc of the tier's row rewritten in the manager's tables), and counts of a slot's own units by def.


static func production(d: AiDriver) -> ProductionManager:
	return Ai27Kit.commander(d).economy.production


## Rewrites every MatchArc roster of `tier` in `pm` to `roster` ({def id: n}); the other tiers keep the shipped rosters.
static func set_roster(pm: ProductionManager, tier: int, roster: Dictionary) -> void:
	var p: ProductionParams = pm.prm
	var def: PackedInt32Array = PackedInt32Array()
	var want: PackedInt32Array = PackedInt32Array()
	var start: PackedInt32Array = PackedInt32Array()
	var size: PackedInt32Array = PackedInt32Array()
	for r: int in p.row_start.size():
		var own: bool = r >= tier * ProductionParams.ARCS and r < (tier + 1) * ProductionParams.ARCS
		var _s: bool = start.push_back(def.size())
		if own:
			for k: Variant in roster.keys():
				var _d: bool = def.push_back(int(k))
				var _w: bool = want.push_back(int(roster[k]))
			var _z: bool = size.push_back(roster.size())
		else:
			for j: int in p.row_size[r]:
				var _d2: bool = def.push_back(p.def[p.row_start[r] + j])
				var _w2: bool = want.push_back(p.want[p.row_start[r] + j])
			var _z2: bool = size.push_back(p.row_size[r])
	p.def = def
	p.want = want
	p.row_start = start
	p.row_size = size


## Own units (ships and ground, not structures) of `slot` by def id.
static func have(w: SimWorld, slot: int, def_id: int) -> int:
	var n: int = 0
	for s: int in w.store().ships:
		n += 1 if w.store().owner[s] == slot and w.store().def_id[s] == def_id else 0
	for s: int in w.store().ground:
		n += 1 if w.store().owner[s] == slot and w.store().def_id[s] == def_id else 0
	return n


static func units(w: SimWorld, slot: int) -> int:
	var n: int = 0
	for s: int in w.store().ships:
		n += 1 if w.store().owner[s] == slot else 0
	for s: int in w.store().ground:
		n += 1 if w.store().owner[s] == slot else 0
	return n
