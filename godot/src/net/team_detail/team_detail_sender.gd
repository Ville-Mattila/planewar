class_name TeamDetailSender extends RefCounted
## Change tracking for one client's TEAM_DETAIL stream (04 s3.7): `build` walks the receiving team's entities of a
## `SimView`, writes a row per factory / unit order / pad / tower / visible field / player and returns only the rows
## that differ from what this client was last sent (the channel is reliable and ordered). The first build after `reset`
## (join, KEYFRAME(ALL), reconnect) is FULL: every non-default row. A row of a recycled slot is compared with the
## default again; a row that stops applying to a live entity (it left the team) is sent back as the default.

var defs: NetDefs
var field_capacity: PackedInt32Array = PackedInt32Array()   ## Ore per field index (features.json order); empty = no fields
var field_visible: Callable = Callable()    ## (field index) -> bool; unset: no field rows (never leaks through fog)
var queuer: Callable = Callable()           ## (factory id, queue position) -> player slot; unset: the factory's owner
var _full: bool = true
var _sent: Dictionary = {}                  # key (section << 16 | index) -> the row last sent
var _ids: Dictionary = {}                   # key -> the EntityId it was sent for
var _wire: TeamDetailWire = TeamDetailWire.new()


func _init(net_defs: NetDefs) -> void:
	defs = net_defs


## The next `build` is FULL.
func reset() -> void:
	_full = true


## The TEAM_DETAIL messages of `team` at `tick` (none when nothing changed); `slots` = the match's player slots.
func build(view: SimView, team: int, tick: int, slots: PackedInt32Array) -> Array[PackedByteArray]:
	return send(view, tick, gather(view, team, slots))


## The rows of `team` as they stand (NET-20: built once per team, then `send` diffs them per client). Uses this
## sender's `defs`, `queuer`, `field_capacity` and `field_visible`; `rows` keeps wire order, `ids` the entity per key.
func gather(view: SimView, team: int, slots: PackedInt32Array) -> TeamDetailBatch:
	var batch: TeamDetailBatch = TeamDetailBatch.new()
	for id: int in view.visible_ids(team):
		if view.team(id) == team:
			_entity(view, id, batch)
	_fields(view, batch)
	var ts: TeamStateView = view.team_state(team)   # player_state walks the store, so it is read for members only
	var members: PackedInt32Array = ts.members.duplicate() if ts != null else PackedInt32Array()
	for s: int in slots:
		batch.put(TeamDetailWire.PLAYERS, s, s, TeamDetailRows.player(view, s, members.has(s)))
	return batch


## The messages that bring this client to `batch`.
func send(view: SimView, tick: int, batch: TeamDetailBatch) -> Array[PackedByteArray]:
	_wire.clear()
	_wire.tick = maxi(tick, 1)
	_wire.full = _full
	if _full:
		_sent.clear()
		_ids.clear()
		_full = false
	_rows_of(batch, false)
	_drop_unseen(view, batch)
	_rows_of(batch, true)
	return TeamDetailCodec.encode(_wire)


# The batch's entity rows (`rest` false) or its field and player rows, in order.
func _rows_of(batch: TeamDetailBatch, rest: bool) -> void:
	for key: int in batch.rows:
		var section: int = key >> 16
		if (section >= TeamDetailWire.FIELDS) == rest:
			var id: int = batch.ids[key]
			var row: PackedByteArray = batch.rows[key]
			_row(section, key & 0xFFFF, id, row)


func _entity(view: SimView, id: int, batch: TeamDetailBatch) -> void:
	var kind: int = view.def_kind(id)
	var i: int = EntityId.slot(id)
	if kind == NetSimView.K_SHIP or kind == NetSimView.K_GROUND:
		batch.put(TeamDetailWire.ORDERS, i, id, TeamDetailRows.order(view, id))
		return
	if kind != NetSimView.K_STRUCTURE:
		return
	var d: int = view.def_id(id)
	if not defs.valid(d):
		return
	if defs.factory[d] != 0:
		batch.put(TeamDetailWire.FACTORIES, i, id, TeamDetailRows.factory(view, id, defs, queuer))
	if defs.pad[d] != 0:
		batch.put(TeamDetailWire.PADS, i, id, TeamDetailRows.pad(view, id))
	if defs.tower[d] != 0:
		batch.put(TeamDetailWire.SUPPLY, i, id, TeamDetailRows.supply(view, id))


# Sends `row` when it differs from what this client holds for `id`: the row last sent, else (entity sections) the default.
func _row(section: int, index: int, id: int, row: PackedByteArray) -> void:
	var key: int = (section << 16) | index
	if _sent.has(key) and _ids[key] == id:
		if _sent[key] == row:
			return
	elif section < TeamDetailWire.FIELDS and row == TeamDetailRows.empty(section, index):
		return
	_wire.add(section, row)
	_sent[key] = row
	_ids[key] = id


func _fields(view: SimView, batch: TeamDetailBatch) -> void:
	if not field_visible.is_valid():
		return
	for k: int in mini(field_capacity.size(), TeamDetailCodec.FIELD_MAX):
		var seen: bool = field_visible.call(k)
		if seen:
			batch.put(TeamDetailWire.FIELDS, k, k, TeamDetailRows.field(k, view.field_remaining(k), field_capacity[k]))


# Entity rows not in this batch: a live entity that left the set is sent back to default; then forgotten.
func _drop_unseen(view: SimView, batch: TeamDetailBatch) -> void:
	for key: int in _sent.keys():
		var section: int = key >> 16
		if section >= TeamDetailWire.FIELDS or batch.rows.has(key):
			continue
		var blank: PackedByteArray = TeamDetailRows.empty(section, key & 0xFFFF)
		var id: int = _ids[key]
		var last: PackedByteArray = _sent[key]
		if view.alive(id) and last != blank:
			_wire.add(section, blank)
		var _a: bool = _sent.erase(key)
		var _b: bool = _ids.erase(key)
