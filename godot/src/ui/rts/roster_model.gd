class_name RosterModel extends RefCounted
## Roster / scoreboard rows (docs/06 s7.7 ROSTER row, 1 Hz): every non-open slot of `SimView.player_state` with the lobby
## name, doctrine, the possessed unit, connection, the Auto economy tag (Adjutant profile `economy`) and `player_score`.
## Pure: the host passes the lobby names (slot -> String); nothing here reads a Node. Numbers in rts.json `roster_*`.

const KIND_HUMAN: int = 0   ## PlayerStateView.kind ordinals (R0 B.3 PlayerKind); test-pinned to PlayerTable
const KIND_BOT: int = 1
const KIND_OPEN: int = 2


## Rows for slots 0..roster_slots_max-1 that are filled, own team first, then by team and slot.
static func build(v: SimView, local_slot: int, names: Dictionary) -> Array[RosterRow]:
	var rows: Array[RosterRow] = []
	var mine: PlayerStateView = v.player_state(local_slot)
	var my_team: int = mine.team if mine != null else 0
	for slot: int in int(RtsParams.param("roster_slots_max")):
		var ps: PlayerStateView = v.player_state(slot)
		if ps == null or ps.kind == KIND_OPEN:
			continue
		rows.append(_row(v, ps, slot, local_slot, my_team, names))
	rows.sort_custom(func(a: RosterRow, b: RosterRow) -> bool: return _before(a, b, my_team))
	return rows


static func _row(v: SimView, ps: PlayerStateView, slot: int, local_slot: int, my_team: int, names: Dictionary) -> RosterRow:
	var r: RosterRow = RosterRow.new()
	r.slot = slot
	r.team = ps.team
	var nm: String = names.get(slot, "")
	r.name = nm
	r.doctrine = ps.doctrine
	r.flying_id = ps.possessed
	r.flying_def = v.def_id(ps.possessed) if ps.possessed != 0 and v.alive(ps.possessed) else -1
	if r.flying_def < 0:
		r.flying_id = 0
	r.connection = connection_of(ps)
	r.auto_economy = ps.adjutant_profile == int(RtsParams.param("roster_economy_profile"))
	var sc: Vector2i = v.player_score(slot)
	r.pilot_score = sc.x
	r.commander_score = sc.y
	r.is_local = slot == local_slot
	r.is_friendly = ps.team == my_team
	r.pickable = r.is_friendly and not r.is_local and r.flying_id != 0 and r.connection != RosterRow.Connection.ELIMINATED
	return r


static func connection_of(ps: PlayerStateView) -> RosterRow.Connection:
	if ps.eliminated:
		return RosterRow.Connection.ELIMINATED
	if ps.kind == KIND_BOT:
		return RosterRow.Connection.BOT
	return RosterRow.Connection.CONNECTED if ps.connected else RosterRow.Connection.DISCONNECTED


static func _before(a: RosterRow, b: RosterRow, my_team: int) -> bool:
	var am: bool = a.team == my_team
	var bm: bool = b.team == my_team
	if am != bm:
		return am
	if a.team != b.team:
		return a.team < b.team
	return a.slot < b.slot


## Locale key of the connection column.
static func connection_key(c: RosterRow.Connection) -> StringName:
	match c:
		RosterRow.Connection.DISCONNECTED:
			return &"ui.roster.conn.disconnected"
		RosterRow.Connection.BOT:
			return &"ui.roster.conn.bot"
		RosterRow.Connection.ELIMINATED:
			return &"ui.roster.conn.eliminated"
	return &"ui.roster.conn.connected"


## Row indices (into `rows`) the pad / keyboard can pick, in focus order.
static func pickable_indices(rows: Array[RosterRow]) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for i: int in rows.size():
		if rows[i].pickable:
			var _a: bool = out.append(i)
	return out
