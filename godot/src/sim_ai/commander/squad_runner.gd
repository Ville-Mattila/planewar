class_name SquadRunner extends RefCounted
## Steps one `Squad` per think (05 s7.6; AI-27), every order through `CommanderHost.submit` (the tier's command cap):
##   FORM     MOVE every member to the rally point (raids FLAG_LOW); a siege member whose reach on its fuel cannot
##            cover the target RETURNs first and is sent on once serviced (a member with no order left outside
##            `form_radius_m`: the clock restarts); INGRESS once `form_ready_frac` of them are within `form_radius_m` of
##            it, or at `form_timeout_s` with at least one there (members still refuelling leave the squad; the leader is
##            the most valuable member at the rally point); none there: home, DONE (orders never accepted: DONE);
##   INGRESS  the leader and every member that cannot escort MOVE to the target (raids FLAG_LOW), the others ESCORT
##            the leader; STRIKE when the leader is within `strike_radius_m` of the target;
##   STRIKE   every member ATTACKs the target (a siege's gun ships the nearest known armed contact by it first); a dead
##            or forgotten target is replaced by the next known one within `strike_radius_m` (raids: a `raid_targets`
##            def; sieges: a structure), none left or `strike_timeout_s`: EGRESS (a public target point with nothing
##            known there is searched for `search_s` first, still flying the INGRESS MOVE);
##   EGRESS   MOVE to the rally point (raids FLAG_LOW), then RETURN once the leader is there or at `egress_timeout_s`;
##   ABORT    (INGRESS, STRIKE) losses above `abort_loss_frac` of the launch value, or (INGRESS) the risk of the rest
##            of the planned route above `abort_risk_mult` x the plan (+ `abort_risk_floor_dps`): EGRESS now. The rest of
##            the route runs from the rally point while the leader is farther from the target than it, then from the
##            leader (like for like with `plan_risk`, measured rally -> target).
## Every state's clock runs whether or not its orders were accepted (FORM, INGRESS, EGRESS time out; going home gives
## up after one more `egress_timeout_s`), so a squad whose orders never go out frees its place.
## Members that die, are POSSESSED or get another player's order (05 s7.9) leave the squad; a squad with none is DONE.
## A state's orders are sent together or not at all (the cap); they are re-sent when the leader or target changes.

var stats_aborts: int = 0
var stats_aborts_strike: int = 0     ## of `stats_aborts`, the ones fired in STRIKE (the rest fired in INGRESS)
var stats_strikes: int = 0
var stats_dry: int = 0              ## squads that reached a public target point and found nothing to strike

var _prm: MilitaryParams
var _ids: PackedInt32Array = PackedInt32Array()
var _ids2: PackedInt32Array = PackedInt32Array()
var _spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.MOVE)


func _init(prm: MilitaryParams) -> void:
	_prm = prm


## One think of `q`; true while it lives (false: DONE, the caller drops it).
func step(q: Squad, tick: int, v: SimView, perc: Perception, tmap: ThreatMap, host: CommanderHost, lock_ticks: int) -> bool:
	_prune(q, tick, v, lock_ticks)
	if q.members.is_empty():
		q.enter(Squad.State.DONE, tick)
		return false
	if q.leader == 0:
		q.leader = _lead(q, v, Vector3.ZERO, -1.0)
		if q.state == Squad.State.INGRESS:
			q.issued = false
	if q.state == Squad.State.INGRESS or q.state == Squad.State.STRIKE:
		_check_abort(q, tick, v, tmap)
	match q.state:
		Squad.State.FORM:
			_form(q, tick, v, host)
		Squad.State.INGRESS:
			_ingress(q, tick, v, host)
		Squad.State.STRIKE:
			_strike(q, tick, v, perc, host)
		Squad.State.EGRESS:
			_egress(q, tick, v, host)
	return q.state != Squad.State.DONE


# Drops dead members (a loss), possessed ones, ones another player ordered inside the lock and ones the RTB rule sent
# home (a system RETURN: the bot never orders a ship off its landing; not losses).
func _prune(q: Squad, tick: int, v: SimView, lock_ticks: int) -> void:
	var i: int = q.members.size() - 1
	while i >= 0:
		var id: int = q.members[i]
		if not v.alive(id):
			q.drop(i, true)
		elif v.possessor(id) != -1:
			q.drop(i, false)
		else:
			var h: OrderSpec = v.order_head(id)
			if h != null and h.issuer != -1 and h.issuer != q.slot and tick - h.issue_tick < lock_ticks:
				q.drop(i, false)
			elif h != null and h.kind == OrderSpec.Kind.RETURN and h.issuer == -1:
				q.drop(i, false)
		i -= 1


# The most valuable member not flying home (the first one on ties), among those within `r` of `at` when `r` >= 0
# (none there: any member); any member when all fly home.
func _lead(q: Squad, v: SimView, at: Vector3, r: float) -> int:
	var best: int = q.members[0]
	var best_v: float = -1.0
	for i: int in q.members.size():
		var h: OrderSpec = v.order_head(q.members[i])
		var val: float = q.member_value[i] if h == null or h.kind != OrderSpec.Kind.RETURN else 0.0
		if r >= 0.0 and v.pos(q.members[i]).distance_squared_to(at) > r * r:
			val -= q.value0 + 1.0
		if val > best_v:
			best_v = val
			best = q.members[i]
	return best


func _check_abort(q: Squad, tick: int, v: SimView, tmap: ThreatMap) -> void:
	var lossy: bool = q.lost > _prm.abort_loss_frac * q.value0
	var risky: bool = false
	if q.state == Squad.State.INGRESS:
		risky = rest_risk(q, v, tmap) > _prm.abort_risk_mult * q.plan_risk + _prm.abort_risk_floor
	if lossy or risky:
		q.aborted = true
		stats_aborts += 1
		if q.state == Squad.State.STRIKE:
			stats_aborts_strike += 1
		q.enter(Squad.State.EGRESS, tick)


## The risk of the rest of `q`'s planned route (05 s7.6 ABORT): from the rally point while the leader is farther from the
## target than it (still behind it or forming), else from the leader; the band is the plan's.
func rest_risk(q: Squad, v: SimView, tmap: ThreatMap) -> float:
	var at: Vector3 = v.pos(q.leader)
	var from: Vector3 = q.rally if at.angle_to(q.target_pos) > q.rally.angle_to(q.target_pos) else at
	return tmap.route_risk(from, q.target_pos, q.band)


func _form(q: Squad, tick: int, v: SimView, host: CommanderHost) -> void:
	var late: bool = tick - q.since >= _prm.form_ticks
	if not q.issued:
		if late:
			q.enter(Squad.State.DONE, tick)      # nothing went out: the members never left
			return
		q.issued = _form_orders(q, v, host)
		if q.issued:
			q.since = tick
		return
	if _rejoin(q, v, host):
		q.since = tick
		late = false
	var ready: int = _near(q, v, q.rally, _prm.form_radius_m)
	var all_in: bool = float(ready) >= _prm.form_ready_frac * float(q.members.size())
	if all_in or (late and ready > 0):
		_drop_refuelling(q, v)
		q.leader = _lead(q, v, q.rally, _prm.form_radius_m)
		q.enter(Squad.State.INGRESS, tick)
	elif late:
		_home(q, tick, host, _prm.form_ticks)


# Members MOVE to the rally point, except a siege's members whose reach on the fuel they have cannot cover the target
# (they were picked on a full tank): those RETURN first. Both or neither.
func _form_orders(q: Squad, v: SimView, host: CommanderHost) -> bool:
	var _a: int = _ids.resize(0)
	var _b: int = _ids2.resize(0)
	for id: int in q.members:
		if q.kind == Squad.Kind.RAID or _prm.reach[v.def_id(id)] * v.fuel01(id) >= RaidPlanner.arc_m(v.pos(id), q.target_pos):
			var _c: bool = _ids.push_back(id)
		else:
			var _d: bool = _ids2.push_back(id)
	if host.cmds_left < (1 if _ids.is_empty() or _ids2.is_empty() else 2):
		return false
	if not _ids.is_empty() and not _order(host, q.slot, _ids, OrderSpec.Kind.MOVE, 0, q.rally, _low(q)):
		return false
	return _ids2.is_empty() or _order(host, q.slot, _ids2, OrderSpec.Kind.RETURN, 0, Vector3.ZERO, 0)


# Members back from refuelling (the RETURN completed at SERVICED: no order left, away from the rally point) MOVE to
# the rally point; true when that order went out (FORM's clock restarts). A member whose MOVE completed (within the
# arrival radius, inside `form_radius_m`) is not re-ordered; a ground member without an order could not get there (its MOVE failed,
# AI-59): not ordered again, so it never holds FORM up.
func _rejoin(q: Squad, v: SimView, host: CommanderHost) -> bool:
	var _a: int = _ids.resize(0)
	var r2: float = _prm.form_radius_m * _prm.form_radius_m
	for id: int in q.members:
		if v.order_head(id) == null and v.def_kind(id) == EntityStore.K_SHIP and v.pos(id).distance_squared_to(q.rally) > r2:
			var _c: bool = _ids.push_back(id)
	return not _ids.is_empty() and _order(host, q.slot, _ids, OrderSpec.Kind.MOVE, 0, q.rally, _low(q))


# Leaving FORM: members still on their refuelling RETURN leave the squad (not losses).
func _drop_refuelling(q: Squad, v: SimView) -> void:
	var i: int = q.members.size() - 1
	while i >= 0:
		var h: OrderSpec = v.order_head(q.members[i])
		if h != null and h.kind == OrderSpec.Kind.RETURN:
			q.drop(i, false)
		i -= 1


func _ingress(q: Squad, tick: int, v: SimView, host: CommanderHost) -> void:
	if tick - q.since >= _prm.ingress_ticks:
		q.enter(Squad.State.EGRESS, tick)
	elif not q.issued:
		q.issued = _ingress_orders(q, v, host)
	elif v.pos(q.leader).distance_to(q.target_pos) <= _prm.strike_radius_m + _agl(q):
		q.enter(Squad.State.STRIKE, tick)
		q.struck = true
		stats_strikes += 1


# Leader + non-escorts MOVE to the target point; the others ESCORT the leader. Both or neither (two commands).
func _ingress_orders(q: Squad, v: SimView, host: CommanderHost) -> bool:
	var _a: int = _ids.resize(0)
	var _b: int = _ids2.resize(0)
	for id: int in q.members:
		if id == q.leader or (_prm.cls[v.def_id(id)] & MilitaryParams.CLS_ESCORT) == 0:
			var _c: bool = _ids.push_back(id)
		else:
			var _d: bool = _ids2.push_back(id)
	if host.cmds_left < (2 if not _ids2.is_empty() else 1):
		return false
	var up: Vector3 = q.target_pos.normalized()
	if not _order(host, q.slot, _ids, OrderSpec.Kind.MOVE, 0, q.target_pos + up * _agl(q), _low(q)):
		return false
	return _ids2.is_empty() or _order(host, q.slot, _ids2, OrderSpec.Kind.ESCORT, q.leader, Vector3.ZERO, 0)


func _strike(q: Squad, tick: int, v: SimView, perc: Perception, host: CommanderHost) -> void:
	if tick - q.since >= _prm.strike_ticks:
		q.enter(Squad.State.EGRESS, tick)
		return
	if q.target == 0 or not perc.knows(q.target, tick):
		var nt: int = _retarget(q, perc, tick)
		if nt == 0:
			if q.target == 0 and tick - q.since < _prm.search_ticks:
				return
			if q.target == 0:
				stats_dry += 1
			q.enter(Squad.State.EGRESS, tick)
			return
		q.target = nt
		q.issued = false
	var dfn: int = _defender(q, perc, tick) if q.kind == Squad.Kind.SIEGE else 0
	if dfn != q.defender:
		q.defender = dfn
		q.issued = false
	if not q.issued:
		q.issued = _strike_orders(q, v, host)


# Gun ships ATTACK the defender (when one), the rest the target.
func _strike_orders(q: Squad, v: SimView, host: CommanderHost) -> bool:
	if q.defender == 0:
		return _order(host, q.slot, q.members, OrderSpec.Kind.ATTACK, q.target, Vector3.ZERO, 0)
	var _a: int = _ids.resize(0)
	var _b: int = _ids2.resize(0)
	for id: int in q.members:
		if (_prm.cls[v.def_id(id)] & MilitaryParams.CLS_FIGHTER) != 0:
			var _c: bool = _ids2.push_back(id)
		else:
			var _d: bool = _ids.push_back(id)
	if host.cmds_left < (2 if not _ids.is_empty() and not _ids2.is_empty() else 1):
		return false
	if not _ids.is_empty() and not _order(host, q.slot, _ids, OrderSpec.Kind.ATTACK, q.target, Vector3.ZERO, 0):
		return false
	return _ids2.is_empty() or _order(host, q.slot, _ids2, OrderSpec.Kind.ATTACK, q.defender, Vector3.ZERO, 0)


# The next usable contact within strike radius of the target point: a raid def (raids) or a structure (sieges), a
# Core first, then value; 0 when none.
func _retarget(q: Squad, perc: Perception, tick: int) -> int:
	var r2: float = _prm.strike_radius_m * _prm.strike_radius_m
	var best: int = 0
	var best_v: float = -1.0
	for i: int in perc.n_known:
		var s: int = perc.known[i]
		var d: int = perc.k_def[s]
		var ok: bool = _prm.raid_w[d] > 0.0 if q.kind == Squad.Kind.RAID else d >= DefRanges.STRUCTURE_BASE
		if not ok or perc.k_id[s] == q.target or not perc.usable(s, tick) or perc.k_pos[s].distance_squared_to(q.target_pos) > r2:
			continue
		var val: float = _prm.value[d] * maxf(_prm.raid_w[d], 1.0) + (_prm.core_value if d == _prm.core_def else 0.0)
		if val > best_v:
			best_v = val
			best = perc.k_id[s]
	return best


# The nearest usable armed contact (a threat profile) within strike radius of the target point; 0 when none.
func _defender(q: Squad, perc: Perception, tick: int) -> int:
	var prof: PackedByteArray = perc.tables.profile_by_def
	var best: int = 0
	var best_d: float = _prm.strike_radius_m * _prm.strike_radius_m
	for i: int in perc.n_known:
		var s: int = perc.known[i]
		if prof[perc.k_def[s]] == 0 or perc.k_seen[s] != perc.last_refresh or not perc.usable(s, tick):
			continue
		var dd: float = perc.k_pos[s].distance_squared_to(q.target_pos)
		if dd < best_d:
			best_d = dd
			best = perc.k_id[s]
	return best


func _egress(q: Squad, tick: int, v: SimView, host: CommanderHost) -> void:
	if tick - q.since >= _prm.egress_ticks:
		_home(q, tick, host, _prm.egress_ticks)
	elif not q.issued:
		q.issued = _order(host, q.slot, q.members, OrderSpec.Kind.MOVE, 0, q.rally, _low(q))
	elif v.pos(q.leader).distance_to(q.rally) <= _prm.form_radius_m:
		_home(q, tick, host, _prm.egress_ticks)


# RETURN every member, then DONE (the members are free again once serviced). A RETURN that is not accepted is retried
# each think until `limit` + `egress_timeout_s` into the state, then the squad gives up (DONE; the RTB rule brings the
# members home).
func _home(q: Squad, tick: int, host: CommanderHost, limit: int) -> void:
	if _order(host, q.slot, q.members, OrderSpec.Kind.RETURN, 0, Vector3.ZERO, 0) or tick - q.since >= limit + _prm.egress_ticks:
		q.enter(Squad.State.DONE, tick)


func _near(q: Squad, v: SimView, p: Vector3, r: float) -> int:
	var k: int = 0
	var r2: float = r * r
	for id: int in q.members:
		if v.pos(id).distance_squared_to(p) <= r2:
			k += 1
	return k


func _low(q: Squad) -> int:
	return OrderSpec.FLAG_LOW if q.kind == Squad.Kind.RAID else 0


func _agl(q: Squad) -> float:
	return _prm.deck_agl_m if q.kind == Squad.Kind.RAID else _prm.siege_agl_m


# One ORDER of `ids` through the host (false: no command left, or the sim refused it).
func _order(host: CommanderHost, slot: int, ids: PackedInt32Array, kind: int, target: int, point: Vector3, flags: int) -> bool:
	if host.cmds_left <= 0 or ids.is_empty():
		return false
	_spec.kind = kind as OrderSpec.Kind
	_spec.target = target
	_spec.point = point
	_spec.flags = flags
	return host.submit(Command.order(slot, ids, _spec)).code == CommandResult.Code.ACCEPTED
