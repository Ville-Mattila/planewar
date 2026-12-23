class_name ScriptedDirector extends RefCounted
## Campaign bot scripts (05 s7.10): an additional command source of a `CommanderBot` slot. A script is a
## `build_orders.json` entry with `mode`; its steps run through `OpeningBook` against the slot's `CommanderHost`, so every
## command takes the `CommandGovernor` and the tier's cap like the bot's own. `wave`, `ping` and tagged `order` steps
## come back here (`act`). Reads own units from the team's `Perception`; a tagged entity is targeted by id only while the
## team knows it (otherwise its mission position), so a script sees no more than the bot does. S4: the slots, the mission
## tags and the undrained pings (`serialize`); scripts and assignments are session configuration (restore with the same ones).

var st_waves: int = 0
var st_tasks: int = 0
var st_pings: int = 0

var _p: BookParams
var _sites: MapSites
var _scripts: Array[OpeningBook] = []
var _slots: Array[ScriptSlot] = []
var _marks: ScriptMarks = ScriptMarks.new()    ## mission tags and undrained pings
var _route: ScriptRoute
var _spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.MOVE)
var _ids: PackedInt32Array = PackedInt32Array()
# the think being run (set by `think`)
var _cur: ScriptSlot = null
var _v: SimView
var _perc: Perception
var _tick: int = 0
var _hz: int = 30


func _init(params: BookParams, sites: MapSites, tick_hz: int, route: ScriptRoute) -> void:
	_p = params
	_route = route
	_sites = sites
	_hz = tick_hz


## A compiled script (`mode` entry of build_orders.json).
func add_script(script: OpeningBook) -> void:
	_scripts.append(script)


## Binds script `script_id` to bot `slot` (session bootstrap, from the `MissionDef`); false for an unknown id.
func bind_script(slot: int, script_id: StringName) -> bool:
	for s: OpeningBook in _scripts:
		if s.id != script_id:
			continue
		var old: ScriptSlot = slot_of(slot)
		if old != null:
			_slots.erase(old)
		_slots.append(ScriptSlot.new(slot, s))
		return true
	return false


## A mission entity tag: its `id` (0 for a plain location) and unit direction.
func set_tag(tag: StringName, id: int, dir: Vector3) -> void:
	_marks.set_tag(tag, id, dir)


func has_scripts() -> bool:
	return not _slots.is_empty()


## The slot's script state, null without one.
func slot_of(slot: int) -> ScriptSlot:
	for s: ScriptSlot in _slots:
		if s.slot == slot:
			return s
	return null


## Pings issued since the last call: `{slot: int, ping: StringName, dir: Vector3}` (the host relays them).
func drain_pings() -> Array[Dictionary]:
	var out: Array[Dictionary] = _marks.pings.duplicate()
	_marks.pings.clear()
	return out


## Frees finished and taken-over held units and runs the slot's script for this think (after `host.bind_think`), at most `budget` steps.
func think(slot: int, tick: int, view: SimView, perc: Perception, host: CommanderHost, ctx: BookContext, budget: int) -> void:
	var s: ScriptSlot = slot_of(slot)
	if s == null:
		return
	_cur = s
	_v = view
	_perc = perc
	_tick = tick
	_release()   # also after the last step: the squads get the units back
	if s.run.done:
		return
	host.director = self
	var _n: int = s.book.think(s.run, ctx, host, tick, _hz, _p, budget)
	if s.run.issued == 0:
		_abandon()


# No wave step is in flight: members of one given up half-way are nobody's.
func _abandon() -> void:
	for id: int in _cur.wave:
		var i: int = _cur.held.find(id)
		if i >= 0:
			_cur.held.remove_at(i)
	_cur.wave.clear()


## Drops held units that died, have no order left, or were possessed or ordered by another player.
func _release() -> void:
	var i: int = _cur.held.size() - 1
	while i >= 0:
		var id: int = _cur.held[i]
		if not _v.alive(id) or _v.order_head(id) == null or _taken(id):
			_cur.held.remove_at(i)
		i -= 1


## One attempt at a script step (`CommanderHost.script_step`): an `OpeningBook.Out`.
func act(step: ScriptStep, host: CommanderHost) -> int:
	if step.kind == OpeningBook.Do.WAVE:
		return _wave(step, host)
	if step.kind == OpeningBook.Do.TASK:
		return _task(step, host)
	var dir: Vector3 = _dir(step.target, host)
	if dir == Vector3.ZERO:
		return OpeningBook.Out.FAIL
	_marks.pings.append({"slot": _cur.slot, "ping": step.ping, "dir": dir})
	st_pings += 1
	return OpeningBook.Out.DONE


# The wave: its exact composition is gathered once, then one MOVE per route leg and the ATTACK, each sent when the leg
# before it is reached or times out (`run.issued` = legs sent, `run.cand_k` = legs passed). A flight never stalls the step.
func _wave(step: ScriptStep, host: CommanderHost) -> int:
	var run: BookRun = _cur.run
	if run.issued == 0 and not _gather_wave(step, host):
		return OpeningBook.Out.WAIT
	while run.issued <= step.route.size():
		_drop_unavailable()
		if _cur.wave.is_empty():
			return OpeningBook.Out.FAIL
		if run.issued > 0 and run.cand_k != run.issued:
			var from: Vector3 = _dir(step.route[run.issued - 1], host)
			if not _route.arrived(_v, _cur.wave, _point(from, _p.move_agl_m)):
				var limit: float = _route.limit_s(_v, _cur.wave, float(run.rejects), _p)
				if float(_tick - run.wait_tick) < limit * float(_hz):
					run.due_tick = _tick   # in flight: the stall clock starts over
					return OpeningBook.Out.WAIT
				Log.warn(&"ai", "script %s (slot %d) step %d: leg %d to %s not reached in %.0f s, skipped" % [_cur.book.id, _cur.slot,
						run.cursor, run.issued, step.route[run.issued - 1].written, limit])
			run.cand_k = run.issued   # latched: the leg stays passed while the next one waits for the cap
		if host.cmds_left <= 0:
			return OpeningBook.Out.WAIT
		var length: int = _leg_m(step, run.issued, host)   # read before the order goes out
		var out: int = _leg(step, run.issued, host)
		if out != OpeningBook.Out.DONE:
			return out
		run.issued += 1
		run.wait_tick = _tick   # this leg's flight clock
		run.rejects = length    # and its length: a wave step has no placement rejects
	_cur.wave.clear()
	st_waves += 1
	return OpeningBook.Out.DONE


# Metres of leg `k`: from the route point before it; the first leg from the farthest member.
func _leg_m(step: ScriptStep, k: int, host: CommanderHost) -> int:
	if k >= step.route.size():
		return 0   # the ATTACK is not waited on
	var to: Vector3 = _dir(step.route[k], host)
	if k == 0:
		return roundi(_route.farthest_m(_v, _cur.wave, to))
	return roundi(ScriptRoute.arc_m(_dir(step.route[k - 1], host), to))


# Sends leg `k` to the wave: a MOVE to `route[k]`, after the last one the ATTACK on the target.
func _leg(step: ScriptStep, k: int, host: CommanderHost) -> int:
	var last: bool = k == step.route.size()
	var place: ScriptPlace = step.target if last else step.route[k]
	var dir: Vector3 = _dir(place, host)
	if dir == Vector3.ZERO:
		return OpeningBook.Out.FAIL
	_reset_spec(OrderSpec.Kind.ATTACK if last else OrderSpec.Kind.MOVE, 0)
	_spec.target = _known(place) if last else 0
	_spec.point = _point(dir, 0.0 if last else _p.move_agl_m)
	var out: int = _send(host, _cur.wave)
	if out == OpeningBook.Out.DONE and k == 0:
		_cur.held.append_array(_cur.wave)
	return out


func _gather_wave(step: ScriptStep, host: CommanderHost) -> bool:
	_cur.wave.clear()
	for i: int in step.defs.size():
		if not _take(step.defs, step.defs[i], step.counts[i], Vector3.ZERO, host, _cur.wave):
			_cur.wave.clear()
			return false
	return true


# An `order` of `n` free units of the classes, nearest to the target first.
func _task(step: ScriptStep, host: CommanderHost) -> int:
	var target: int = 0
	var dir: Vector3 = Vector3.ZERO
	if step.order_kind != OrderSpec.Kind.RETURN:
		dir = _dir(step.target, host)
		if dir == Vector3.ZERO:
			return OpeningBook.Out.FAIL
		target = _known(step.target)
	if step.order_kind == OrderSpec.Kind.ESCORT and (target == 0 or _v.team(target) != _v.player_state(_cur.slot).team):
		return OpeningBook.Out.WAIT   # the escortee is not there (yet): the stall clock skips the step
	var near: Vector3 = Vector3.ZERO   # RETURN names no place: any free unit
	if step.order_kind == OrderSpec.Kind.ESCORT:
		near = _v.pos(target)
	elif dir != Vector3.ZERO:
		near = _point(dir, 0.0)
	_ids.clear()
	if host.cmds_left <= 0 or not _take(step.defs, -1, step.counts[0], near, host, _ids, target):
		return OpeningBook.Out.WAIT
	_reset_spec(step.order_kind, 0)
	if step.order_kind == OrderSpec.Kind.ATTACK or step.order_kind == OrderSpec.Kind.GUARD:
		_spec.target = target
		_spec.point = _point(dir, 0.0)
	elif step.order_kind == OrderSpec.Kind.ESCORT:
		_spec.target = target
		_spec.escort_mode = step.escort_mode as OrderSpec.EscortMode
		_spec.escort_slot = step.escort_slot
		_spec.focus = _known(step.focus) if step.focus != null else 0
	elif step.order_kind != OrderSpec.Kind.RETURN:
		_spec.point = _point(dir, _p.move_agl_m)
	var out: int = _send(host, _ids)
	if out == OpeningBook.Out.DONE:
		_cur.held.append_array(_ids)
		st_tasks += 1
	return out


func _reset_spec(kind: int, flags: int) -> void:
	_spec.kind = kind as OrderSpec.Kind
	_spec.flags = flags
	_spec.target = 0
	_spec.point = Vector3.ZERO
	_spec.escort_mode = OrderSpec.EscortMode.FORM
	_spec.escort_slot = -1
	_spec.focus = 0


func _send(host: CommanderHost, ids: PackedInt32Array) -> int:
	var r: CommandResult = host.submit(Command.order(_cur.slot, ids, _spec))
	if r.code == CommandResult.Code.ACCEPTED:
		return OpeningBook.Out.DONE
	return OpeningBook.Out.FAIL if r.code == CommandResult.Code.REJECTED_MALFORMED else OpeningBook.Out.WAIT


# Appends `n` free own units of `defs` (only def `only` when >= 0) to `out`, nearest `near` first when non-zero, undocked
# before docked; false and `out` short when there are not that many. `skip` (the order's own target) is never picked.
func _take(defs: PackedInt32Array, only: int, n: int, near: Vector3, host: CommanderHost, out: PackedInt32Array, skip: int = 0) -> bool:
	for _i: int in n:
		var best: int = 0
		var best_d: float = INF
		for i: int in _perc.n_own:
			var id: int = _perc.own_id[i]
			var d_def: int = _perc.own_def[i]
			if id == skip or not (d_def == only if only >= 0 else defs.has(d_def)) or out.has(id) or not _free(id, host.military):
				continue
			var d: float = _perc.own_pos[i].distance_squared_to(near) if near != Vector3.ZERO else 0.0
			if (_v.flags(id) & EntityStore.F_DOCKED) != 0:
				d += Sphere.PLANET_RADIUS * Sphere.PLANET_RADIUS * 16.0   # beyond any chord: docked ones last
			if d < best_d:
				best_d = d
				best = id
		if best == 0:
			return false
		var _a: bool = out.push_back(best)
	return true


# 05 s7.9: own, not POSSESSED, not under a human's order inside the lock; and not flying home, held or in a squad.
func _free(id: int, military: MilitaryManager) -> bool:
	if _v.owner(id) != _cur.slot or _cur.held.has(id) or _taken(id):
		return false
	if military != null and military.in_squad(_cur.slot, id):
		return false
	var h: OrderSpec = _v.order_head(id)
	return h == null or h.kind != OrderSpec.Kind.RETURN


# Between legs a member may die, be possessed, take a teammate's order or be flying home: it leaves the wave (and the
# reservation), or the governor would hold the whole ORDER (05 s7.9) and a RETURN would be overwritten.
func _drop_unavailable() -> void:
	var i: int = _cur.wave.size() - 1
	while i >= 0:
		var id: int = _cur.wave[i]
		var h: OrderSpec = _v.order_head(id) if _v.alive(id) else null
		if not _v.alive(id) or _taken(id) or (h != null and h.kind == OrderSpec.Kind.RETURN):
			var j: int = _cur.held.find(id)
			if j >= 0:
				_cur.held.remove_at(j)
			_cur.wave.remove_at(i)
		i -= 1


# POSSESSED, or under another player's order inside the human-order lock.
func _taken(id: int) -> bool:
	if _v.possessor(id) != -1:
		return true
	var h: OrderSpec = _v.order_head(id)
	return h != null and h.issuer != -1 and h.issuer != _cur.slot and float(_tick - h.issue_tick) < _p.lock_s * float(_hz)


# The tagged entity's id while the team owns or knows it, else 0 (the order goes to the point).
func _known(place: ScriptPlace) -> int:
	if place == null or place.tag == &"":
		return 0
	var id: int = _marks.id_of(place.tag)
	if id == 0 or not _v.alive(id):
		return 0
	return id if _v.team(id) == _v.player_state(_cur.slot).team or _perc.knows(id, _tick) else 0


# Unit direction of a place, ZERO when the mission or map has none.
func _dir(place: ScriptPlace, host: CommanderHost) -> Vector3:
	if place.tag != &"":
		return _marks.dir_of(place.tag)
	if place.enemy_start:
		return _enemy_start()
	var a: Vector3 = host.planner.anchor(place.token, _cur.slot, 0)
	return a.normalized()


func _enemy_start() -> Vector3:
	var home: Vector3 = _sites.slot_dir(_cur.slot)
	var team: int = _v.player_state(_cur.slot).team
	var best: Vector3 = Vector3.ZERO
	var best_a: float = INF
	for s: int in _sites.slot_count():
		if s == _cur.slot or not _sites.has_slot(s):
			continue
		var ps: PlayerStateView = _v.player_state(s)
		if ps.team == team or ps.kind == PlayerTable.KIND_OPEN:
			continue
		var a: float = home.angle_to(_sites.slot_dir(s))
		if a < best_a:
			best_a = a
			best = _sites.slot_dir(s)
	return best


func _point(dir: Vector3, agl_m: float) -> Vector3:
	return dir * (Sphere.PLANET_RADIUS + _v.terrain_height(dir) + agl_m)


## The slots, the tags (the mission binds their ids at spawn, a load spawns nothing) and the pings (`ScriptMarks`).
func serialize() -> PackedByteArray:
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.put_u32(_slots.size())
	for s: ScriptSlot in _slots:
		s.write(b)
	_marks.write(b)
	return b.data_array


## Empty bytes restart every script and drop the pings (the tags stay); other bytes replace slots, tags and pings. False
## (scripts restarted) for bytes that are malformed or name other assignments.
func deserialize(bytes: PackedByteArray) -> bool:
	for s: ScriptSlot in _slots:
		s.reset()
	_marks.pings.clear()
	if bytes.is_empty():
		return true
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.data_array = bytes
	if bytes.size() < 4 or b.get_u32() != _slots.size():
		return false
	for _i: int in _slots.size():
		if b.get_available_bytes() < 8:
			return _refuse()
		var s: ScriptSlot = slot_of(b.get_32())
		if s == null or b.get_utf8_string() != String(s.book.id) or not s.read(b):
			return _refuse()
	return _marks.read(b) and b.get_available_bytes() == 0 or _refuse()


func _refuse() -> bool:
	for s: ScriptSlot in _slots:
		s.reset()
	_marks.pings.clear()
	return false
