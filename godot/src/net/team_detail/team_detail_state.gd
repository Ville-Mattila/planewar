class_name TeamDetailState extends RefCounted
## The client half of TEAM_DETAIL (04 s3.7): the rows last received, per roster index (field index, player slot), and
## the ship <-> pad pairs of the DOCKED / LAUNCHED events (R0 B.23 A-116). A row is bound to the roster generation it
## arrived for, so a recycled slot never shows its previous occupant; FULL drops every row. Reads allocate nothing
## (`order_head` / `pending_order` hand out one reused `OrderSpec` per roster index).

const ROW_SECTIONS: int = 4                 ## factories, orders, pads, supply (TeamDetailWire ordinals 0-3)

var roster: Roster
var received: bool = false                  ## true once a TEAM_DETAIL has been applied
var tick: int = 0
var field_capacity: PackedInt32Array = PackedInt32Array()   ## Ore per field index, from the loaded map (app)
var _rows: Array[Dictionary] = [{}, {}, {}, {}]             # section -> roster index -> row bytes
var _gens: Dictionary = {}                                  # (section << 16 | index) -> generation, -1 not yet bound
var _head: Dictionary = {}                                  # roster index -> OrderSpec
var _pend: Dictionary = {}
var _fields: Dictionary = {}                                # field index -> remaining01 byte
var _players: Dictionary = {}                               # player slot -> row bytes
var _partner: PackedInt32Array = PackedInt32Array()         # roster index -> docked partner index, -1 none
var _wire: TeamDetailWire = TeamDetailWire.new()


func _init(roster_ref: Roster) -> void:
	roster = roster_ref
	var _r: int = _partner.resize(Roster.ENTITY_SLOTS)
	_partner.fill(-1)


## One TEAM_DETAIL message; false (and nothing changed) when malformed.
func receive(b: PackedByteArray) -> bool:
	if not TeamDetailCodec.decode(b, _wire):
		return false
	if _wire.full:
		_clear()
	received = true
	tick = _wire.tick
	for s: int in ROW_SECTIONS:
		for k: int in _wire.count(s):
			_apply_row(s, _wire.entry(s, k))
	for k: int in _wire.count(TeamDetailWire.FIELDS):
		var f: PackedByteArray = _wire.entry(TeamDetailWire.FIELDS, k)
		_fields[f.decode_u16(0)] = f[2]
	for k: int in _wire.count(TeamDetailWire.PLAYERS):
		var p: PackedByteArray = _wire.entry(TeamDetailWire.PLAYERS, k)
		_players[int(p[0])] = p
	return true


func _clear() -> void:
	for d: Dictionary in _rows:
		d.clear()
	_gens.clear()
	_fields.clear()
	_players.clear()


func _apply_row(section: int, data: PackedByteArray) -> void:
	var i: int = data.decode_u16(0)
	_rows[section][i] = data
	_gens[(section << 16) | i] = roster.generation_of(i)
	if section == TeamDetailWire.ORDERS:
		_apply_order(i, data)


func _apply_order(i: int, data: PackedByteArray) -> void:
	if data[2] != TeamDetailCodec.NO_KIND:
		var h: OrderSpec = _spec(_head, i)
		h.kind = data[2] as OrderSpec.Kind
		h.issuer = -1 if data[4] == TeamDetailCodec.NO_KIND else data[4]
		h.point = Vector3.ZERO
		if (data[5] & TeamDetailCodec.ORDER_HAS_POINT) != 0:
			h.point = Codec.dequantize_pos(Codec.read_pos(data, TeamDetailCodec.ORDER_FIXED_BYTES))
	if data[3] != TeamDetailCodec.NO_KIND:
		_spec(_pend, i).kind = data[3] as OrderSpec.Kind


func _spec(specs: Dictionary, i: int) -> OrderSpec:
	if not specs.has(i):
		specs[i] = OrderSpec.new()
	return specs[i]


## The row of roster index `i` in `section` (factories..supply), empty when none was received for this generation.
func row(section: int, i: int) -> PackedByteArray:
	var rows: Dictionary = _rows[section]
	if not rows.has(i):
		return PackedByteArray()
	var key: int = (section << 16) | i
	var g: int = _gens[key]
	if g < 0:                                   # arrived before its ENTITY_META: binds to the first occupant seen
		_gens[key] = roster.generation_of(i)
	elif g != roster.generation_of(i):
		return PackedByteArray()
	return rows[i]


## Roster indices that have a row in `section` (any generation).
func indices(section: int) -> Array:
	return _rows[section].keys()


func head_spec(i: int) -> OrderSpec:
	var r: PackedByteArray = row(TeamDetailWire.ORDERS, i)
	return _head[i] if not r.is_empty() and r[2] != TeamDetailCodec.NO_KIND else null


func pending_spec(i: int) -> OrderSpec:
	var r: PackedByteArray = row(TeamDetailWire.ORDERS, i)
	return _pend[i] if not r.is_empty() and r[3] != TeamDetailCodec.NO_KIND else null


## Field `node`'s remaining byte, -1 when not received.
func field_byte(node: int) -> int:
	return _fields.get(node, -1)


## Player `slot`'s score / early-share row, empty when not received.
func player_row(slot: int) -> PackedByteArray:
	return _players.get(slot, PackedByteArray())


## DOCKED (ship, pad roster indices): the pair; either end's earlier pair ends.
func on_docked(ship: int, pad: int) -> void:
	if ship < 0 or pad < 0 or ship >= Roster.ENTITY_SLOTS or pad >= Roster.ENTITY_SLOTS:
		return
	_unlink(ship)
	_unlink(pad)
	_partner[ship] = pad
	_partner[pad] = ship


## LAUNCHED: the pair ends, and the pad's TEAM_DETAIL row no longer names the ship as its occupant.
func on_launched(ship: int, pad: int) -> void:
	if ship < 0 or ship >= Roster.ENTITY_SLOTS:
		return
	_unlink(ship)
	var rows: Dictionary = _rows[TeamDetailWire.PADS]
	if rows.has(pad):
		var r: PackedByteArray = rows[pad]
		if r.decode_u16(2) == ship:
			r.encode_u16(2, TeamDetailCodec.NO_INDEX)
			rows[pad] = r


## ROSTER_REMOVE: the event pair of `index` ends (the events that would end it are roster scope and dropped).
func on_remove(index: int) -> void:
	if index >= 0 and index < Roster.ENTITY_SLOTS:
		_unlink(index)


## The docked partner of roster index `i` from the events, -1 none.
func partner(i: int) -> int:
	return _partner[i] if i >= 0 and i < Roster.ENTITY_SLOTS else -1


func _unlink(i: int) -> void:
	var j: int = _partner[i]
	if j >= 0:
		_partner[j] = -1
		_partner[i] = -1
