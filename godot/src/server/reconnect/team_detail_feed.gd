class_name TeamDetailFeed extends RefCounted
## TEAM_DETAIL (0x92) of ServerFeed (04 s3.7; NET-20 wiring of NET-39): one change-tracking TeamDetailSender per peer,
## the rows gathered once per team and tick and diffed per peer (03 s4.2 row 12). FULL follows every KEYFRAME(ALL); the
## deltas go at 2 Hz on the team's tick of the period, so at most one team is gathered in a tick. Queue owners come from
## Production, Ore Field capacities from the loaded map, and a field's remaining Ore is sent only while a sensor of the
## team sees it (`Vision.sees`).

const PERIOD_TICKS: int = 15

var messages: int = 0
var bytes: int = 0
var gathers: int = 0

var _defs: NetDefs
var _rows: TeamDetailSender                 # gathers; configured per team
var _batches: Dictionary[int, TeamDetailBatch] = {}
var _tick: int = -1


func _init(defs: NetDefs) -> void:
	_defs = defs
	_rows = TeamDetailSender.new(defs)


## True on the delta tick of `team`.
static func due(team: int, t: int) -> bool:
	return t % PERIOD_TICKS == team % PERIOD_TICKS


## Sends `p` its changed rows at tick `t`; `full` restarts its tracking first. `slots` = the match's player slots.
func send(p: ServerPeer, world: SimWorld, t: int, slots: PackedInt32Array, full: bool) -> void:
	if p.detail == null:
		p.detail = TeamDetailSender.new(_defs)
	if full:
		p.detail.reset()
	var view: SimView = world.view()
	var batch: TeamDetailBatch = _scores(view, slots) if p.watches() else _batch(world, p.link.team, t, slots)
	for message: PackedByteArray in p.detail.send(view, t, batch):
		p.send(Protocol.CH_EVENTS, message)
		messages += 1
		bytes += message.size()


# A watcher (NET-26, NET-70) sees no team's economy: only the players[] rows (scores), no team's orders, factories, pads or fields.
func _scores(view: SimView, slots: PackedInt32Array) -> TeamDetailBatch:
	var batch: TeamDetailBatch = TeamDetailBatch.new()
	for s: int in slots:
		batch.put(TeamDetailWire.PLAYERS, s, s, TeamDetailRows.player(view, s, false))
	return batch


func _batch(world: SimWorld, team: int, t: int, slots: PackedInt32Array) -> TeamDetailBatch:
	if t != _tick:
		_tick = t
		_batches.clear()
	if _batches.has(team):
		return _batches[team]
	var economy: EconomyHub = world.economy()
	if economy != null:
		var production: Production = economy.production
		_rows.queuer = func(factory: int, k: int) -> int: return production.queuer(EntityId.slot(factory), k)
		_rows.field_capacity = economy.harvest.fields.capacity
		var seen: PackedByteArray = _look(world, economy.harvest.fields, team)
		_rows.field_visible = func(k: int) -> bool: return seen[k] != 0   # captures no self: no reference cycle
	gathers += 1
	var batch: TeamDetailBatch = _rows.gather(world.view(), team, slots)
	_batches[team] = batch
	return batch


# Per field: 1 when some sensor of `team` sees it.
func _look(world: SimWorld, fields: OreFields, team: int) -> PackedByteArray:
	var view: SimView = world.view()
	var n: int = fields.count()
	var seen: PackedByteArray = PackedByteArray()
	var _r: int = seen.resize(n)
	if n == 0 or world.vision == null:
		return seen
	var at: PackedVector3Array = PackedVector3Array()
	for k: int in n:
		var dir: Vector3 = fields.dir_of(k)
		var _a: bool = at.push_back(dir * (Sphere.PLANET_RADIUS + view.terrain_height(dir)))
	var vision: Vision = world.vision
	for id: int in view.visible_ids(team):
		if view.team(id) != team or view.def_id(id) >= Vision.DEF_N:
			continue
		var row: int = clampi(view.owner(id), 0, Vision.OWNERS - 1) * Vision.DEF_N + view.def_id(id)
		var sensor: float = vision.sensor_r[row]
		var reveal: float = vision.reveal_r[row]
		if sensor <= 0.0 and reveal <= 0.0:
			continue
		var pos: Vector3 = view.pos(id)
		for k: int in n:
			if seen[k] == 0 and Vision.sees(pos, at[k], sensor, reveal):
				seen[k] = 1
	return seen
