class_name NetTeamReads
## NetSimView's TEAM_DETAIL, TEAM_STATE and player-table reads (04 s3.7, R0 B.22 A-111, B.23 A-116). Static. Every
## per-entity TEAM_DETAIL read answers the SimView default for an entity of another team (the rows are own-team only).


## Roster index of `id` when it is a live own-team entity, else -1.
static func _own(v: NetSimView, id: int) -> int:
	var i: int = v.index_of(id)
	return i if i >= 0 and v.roster.team_of(i) == v.team_id else -1


static func _row(v: NetSimView, id: int, section: int) -> PackedByteArray:
	var i: int = _own(v, id)
	return v.detail.row(section, i) if i >= 0 else PackedByteArray()


## The id of roster index `i` when it is a live entry, else 0.
static func _id(v: NetSimView, i: int) -> int:
	return v.id_at(i) if i >= 0 and i < Roster.ENTITY_SLOTS and v.live(i) else 0


static func order_head(v: NetSimView, id: int) -> OrderSpec:
	var i: int = _own(v, id)
	var spec: OrderSpec = v.detail.head_spec(i) if i >= 0 else null
	if spec == null:
		return null
	var t: int = v.detail.row(TeamDetailWire.ORDERS, i).decode_u16(6)
	spec.target = _id(v, t)
	return spec


static func pending_order(v: NetSimView, id: int) -> OrderSpec:
	var i: int = _own(v, id)
	return v.detail.pending_spec(i) if i >= 0 else null


static func order_issuer(v: NetSimView, id: int) -> int:
	var r: PackedByteArray = _row(v, id, TeamDetailWire.ORDERS)
	return -1 if r.is_empty() or r[4] == TeamDetailCodec.NO_KIND else r[4]


static func pad_occupant(v: NetSimView, pad: int) -> int:
	var i: int = _own(v, pad)
	if i < 0:
		return 0
	var j: int = v.detail.partner(i)
	if j < 0:
		var r: PackedByteArray = v.detail.row(TeamDetailWire.PADS, i)
		j = r.decode_u16(2) if not r.is_empty() else -1
	return _id(v, j)


static func pad_queue(v: NetSimView, pad: int) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	var r: PackedByteArray = _row(v, pad, TeamDetailWire.PADS)
	if r.is_empty():
		return out
	for k: int in r[4]:
		var id: int = _id(v, r.decode_u16(5 + 2 * k))
		if id != 0:
			var _a: bool = out.push_back(id)
	return out


static func production_queue(v: NetSimView, factory: int) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	var r: PackedByteArray = _row(v, factory, TeamDetailWire.FACTORIES)
	if r.is_empty():
		return out
	for k: int in r[2]:
		var _a: bool = out.push_back(r.decode_u16(3 + 3 * k))
	return out


static func production_progress01(v: NetSimView, factory: int) -> float:
	var r: PackedByteArray = _row(v, factory, TeamDetailWire.FACTORIES)
	return float(r[3 + 3 * r[2]]) / NetSimView.BYTE_MAX if not r.is_empty() else 0.0


## The auto-replenish roster of `player` as carried on any of their factories.
static func auto_replenish_target(v: NetSimView, player: int, def_id: int) -> int:
	for i: int in v.detail.indices(TeamDetailWire.FACTORIES):
		if v.roster.team_of(i) != v.team_id or v.roster.owner_of(i) != player or not v.live(i):
			continue
		var r: PackedByteArray = v.detail.row(TeamDetailWire.FACTORIES, i)
		if r.is_empty():
			continue
		var at: int = 3 + 3 * r[2] + 3
		for k: int in r[at - 1]:
			if r.decode_u16(at + 3 * k) == def_id:
				return r[at + 3 * k + 2]
		return 0
	return 0


static func supply01(v: NetSimView, id: int) -> float:
	var r: PackedByteArray = _row(v, id, TeamDetailWire.SUPPLY)
	return float(r[2]) / NetSimView.BYTE_MAX if not r.is_empty() else 0.0


static func field_remaining(v: NetSimView, node: int) -> int:
	var b: int = v.detail.field_byte(node)
	if b < 0 or node >= v.detail.field_capacity.size():
		return 0
	return roundi(float(b) / NetSimView.BYTE_MAX * float(v.detail.field_capacity[node]))


static func player_score(v: NetSimView, slot: int) -> Vector2i:
	var r: PackedByteArray = v.detail.player_row(slot)
	return Vector2i(r.decode_u32(1), r.decode_u32(5)) if not r.is_empty() else Vector2i.ZERO


## The roster index paired with `i` (a pad and its docked ship): the DOCKED event, else the own-team pad rows; -1 none.
static func linked_index(v: NetSimView, i: int) -> int:
	var j: int = v.detail.partner(i)
	if j >= 0 or v.roster.team_of(i) != v.team_id:
		return j
	var r: PackedByteArray = v.detail.row(TeamDetailWire.PADS, i)
	if not r.is_empty() and r.decode_u16(2) != TeamDetailCodec.NO_INDEX:
		return r.decode_u16(2)
	for p: int in v.detail.indices(TeamDetailWire.PADS):
		var q: PackedByteArray = v.detail.row(TeamDetailWire.PADS, p)
		if not q.is_empty() and q.decode_u16(2) == i and v.roster.team_of(p) == v.team_id:
			return p
	return -1


## `link`: a wreck's towing ship (TETHERED pairs, NET-63), else the pad <-> docked ship pair; 0 otherwise.
static func link(v: NetSimView, id: int) -> int:
	var i: int = v.index_of(id)
	if i < 0:
		return 0
	if NetTow.is_wreck_index(i):
		var s: int = v.tow.pair_of(i)
		return v.id_at(s) if s >= 0 else 0
	return _id(v, linked_index(v, i))


## TEAM_STATE plus the members it lists; another team (or before the first TEAM_STATE) is the default view with
## `unknown`; null outside 0..7. `out` is the view's reused instance.
static func team_state(v: NetSimView, t: int, out: TeamStateView) -> TeamStateView:
	_reset_team(out, t)
	if not v.team_flags_known(t):
		out.unknown = true
		return out
	var w: TeamStateWire = v.team_wire
	out.ore = w.ore
	out.ice = w.ice
	out.ore_cap = w.ore_cap
	out.ice_cap = w.ice_cap
	out.power_supply = float(w.power_supply)
	out.power_demand = float(w.power_demand)
	out.unit_cap = w.unit_cap
	out.structure_cap = w.structure_cap
	out.flags = w.flags
	for s: int in w.member_slot:
		var _a: bool = out.members.push_back(s)
	return out


static func _reset_team(out: TeamStateView, t: int) -> void:
	out.team = t
	out.unknown = false
	out.ore = 0
	out.ice = 0
	out.ore_cap = 0
	out.ice_cap = 0
	out.power_supply = 0.0
	out.power_demand = 0.0
	out.unit_cap = 0
	out.structure_cap = 0
	out.members.clear()
	out.eliminated = false
	out.flags = 0


## WELCOME table + PLAYER_STATUS + TEAM_STATE member counts + TEAM_DETAIL early share; `unknown` for another team's
## player (its private fields are not received) and for a slot WELCOME did not list.
static func player_state(v: NetSimView, slot: int, out: PlayerStateView) -> PlayerStateView:
	var p: NetPlayers = v.players
	out.slot = slot
	var listed: bool = p.listed[slot] != 0
	out.team = p.team[slot]
	out.kind = p.kind[slot] if listed else PlayerStateView.new().kind
	var d: int = p.doctrine[slot]
	out.doctrine = StringName(v.defs.doctrine_ids[d]) if listed and d < v.defs.doctrine_ids.size() else &""
	out.unknown = not listed or out.team != v.team_id
	var st: int = p.status[slot]
	out.eliminated = st == Protocol.PlayerStatus.ELIMINATED_COMMANDER
	out.connected = listed and (st < 0 or st == Protocol.PlayerStatus.CONNECTED or st == Protocol.PlayerStatus.RECONNECTED)
	out.disconnect_tick = p.status_tick[slot] if st == Protocol.PlayerStatus.DISCONNECTED_GRACE else -1
	out.commander_rights = listed and not out.eliminated
	out.possessed = _id(v, p.possessed[slot])
	var k: int = v.team_wire.member_index(slot) if v.team_wire.tick > 0 else -1
	out.unit_count = v.team_wire.member_units[k] if k >= 0 else 0
	out.structure_count = v.team_wire.member_structures[k] if k >= 0 else 0
	var r: PackedByteArray = v.detail.player_row(slot)
	var early: int = r.decode_u16(9) if not r.is_empty() else TeamDetailCodec.EARLY_NONE
	out.early_spend_left_ore = -1 if early == TeamDetailCodec.EARLY_NONE else early
	return out
