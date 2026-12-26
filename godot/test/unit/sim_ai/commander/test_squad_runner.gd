extends GdUnitTestSuite
## AI-27 `SquadRunner.step` transitions (05 s7.6; sim_ai/commander/MODULE.md MM3, MM7): FORM -> INGRESS by the ready
## rule and by the timeout, the leader picked at the rally point; members back with no order inside the arrival radius
## do not keep FORM alive, a member back from refuelling is sent to the rally point alone; ABORT on the rest of the
## planned route (a leader behind the rally point does not abort, a risk rise on the route does) and on losses in
## STRIKE; FORM, INGRESS and EGRESS time out while no order is accepted. A stub view and a recording host (accepted
## orders become the members' order heads); the shipped `military` block.

const HZ: int = 30
const SLOT: int = 2
const AIR_M: float = 250.0


class StubView extends SimView:
	var at: Dictionary[int, Vector3] = {}
	var heads: Dictionary[int, OrderSpec] = {}
	var dart: int = 0
	var ground: PackedInt32Array = PackedInt32Array()

	func def_kind(id: int) -> int:
		return EntityStore.K_GROUND if ground.has(id) else EntityStore.K_SHIP

	func alive(_id: int) -> bool:
		return true

	func pos(id: int) -> Vector3:
		return at[id]

	func def_id(_id: int) -> int:
		return dart

	func fuel01(_id: int) -> float:
		return 1.0

	func possessor(_id: int) -> int:
		return -1

	func order_head(id: int) -> OrderSpec:
		return heads[id] if heads.has(id) else null


## Records every ORDER (kind, ids, target, first point); accepted ones become the members' heads in the view.
class RecHost extends CommanderHost:
	var view: StubView
	var refuse: bool = false
	var kinds: PackedInt32Array = PackedInt32Array()
	var ids: Array[PackedInt32Array] = []
	var points: PackedVector3Array = PackedVector3Array()

	func submit(cmd: Command) -> CommandResult:
		cmds_left -= 1
		var r: CommandResult = CommandResult.new()
		r.code = CommandResult.Code.REJECTED_RATE if refuse else CommandResult.Code.ACCEPTED
		if refuse:
			return r
		var p: PackedByteArray = cmd.payload
		var n: int = p[3]
		var who: PackedInt32Array = PackedInt32Array()
		for i: int in n:
			var _a: bool = who.push_back(p.decode_u32(4 + 4 * i))
		var pt: Vector3 = Vector3.ZERO
		if p[OrderSpec.WIRE_HEADER_BYTES - 1 + 4 * n] > 0:
			var o: int = OrderSpec.WIRE_HEADER_BYTES + 4 * n
			pt = Vector3(p.decode_double(o), p.decode_double(o + 8), p.decode_double(o + 16))
		var _b: bool = kinds.push_back(p[0])
		ids.append(who)
		var _c: bool = points.push_back(pt)
		for id: int in who:
			var h: OrderSpec = OrderSpec.make(p[0] as OrderSpec.Kind, p.decode_u32(4 + 4 * n), pt)
			h.issuer = SLOT
			view.heads[id] = h
		return r


var _v: StubView
var _host: RecHost
var _prm: MilitaryParams
var _run: SquadRunner
var _tmap: ThreatMap


func before_test() -> void:
	var c: ContentSet = Ai16Kit.content()
	_prm = MilitaryParams.from_dict((c.bot_blocks["military"] as Dictionary).duplicate(true), c, HZ)
	_v = StubView.new()
	_v.dart = int(c.entity_index[&"dart"])
	_host = RecHost.new(c, null, null, HZ)
	_host.view = _v
	_run = SquadRunner.new(_prm)
	_tmap = ThreatMap.new(IntelKit.tables())


# A point `m` metres from the target (+Z pole) along the +X great circle, `AIR_M` up.
func _at(m: float) -> Vector3:
	var a: float = m / Sphere.PLANET_RADIUS
	return Vector3(sin(a), 0.0, cos(a)) * (Sphere.PLANET_RADIUS + AIR_M)


# A raid squad, target at the pole, rally `rally_m` out; members ids 1.. at `where` (metres from the target).
func _squad(where: Array[float], values: Array[float], rally_m: float = 2500.0) -> Squad:
	var q: Squad = Squad.new()
	q.kind = Squad.Kind.RAID
	q.slot = SLOT
	q.target_pos = Vector3(0.0, 0.0, Sphere.PLANET_RADIUS)
	q.rally = _at(rally_m)
	q.band = ThreatMap.AIR_DECK
	for k: int in where.size():
		var _a: bool = q.members.push_back(k + 1)
		var _b: bool = q.member_value.push_back(values[k])
		q.value0 += values[k]
		_v.at[k + 1] = _at(where[k])
	q.plan_risk = _tmap.route_risk(q.rally, q.target_pos, q.band)
	return q


func _step(q: Squad, tick: int) -> bool:
	_host.cmds_left = 8
	return _run.step(q, tick, _v, null, _tmap, _host, 2 * HZ)


func test_form_ends_by_the_ready_rule_with_the_leader_at_the_rally_point() -> void:
	var q: Squad = _squad([5500.0, 2500.0, 2600.0], [300.0, 100.0, 100.0])   # the valuable one 3 km behind
	assert_bool(_step(q, 0)).is_true()
	assert_int(_host.kinds[0]).is_equal(OrderSpec.Kind.MOVE)
	assert_bool(_host.points[0].is_equal_approx(q.rally)).is_true()
	assert_int(q.state).is_equal(Squad.State.FORM)
	var _s: bool = _step(q, HZ)
	assert_int(q.state).is_equal(Squad.State.INGRESS)                         # 2 of 3 there >= form_ready_frac
	assert_int(q.leader).is_not_equal(1)
	assert_bool(q.leader == 2 or q.leader == 3).is_true()


func test_form_ends_at_the_timeout_with_one_there_and_goes_home_with_none() -> void:
	var q: Squad = _squad([2500.0, 9000.0, 9500.0], [100.0, 300.0, 300.0])
	var _a: bool = _step(q, 0)
	var _b: bool = _step(q, _prm.form_ticks - 1)
	assert_int(q.state).is_equal(Squad.State.FORM)
	var _c: bool = _step(q, _prm.form_ticks)
	assert_int(q.state).is_equal(Squad.State.INGRESS)
	assert_int(q.leader).is_equal(1)                                          # the only one at the rally point
	var lone: Squad = _squad([9000.0, 9500.0], [100.0, 100.0])
	var _d: bool = _step(lone, 0)
	assert_bool(_step(lone, _prm.form_ticks)).is_false()
	assert_int(lone.state).is_equal(Squad.State.DONE)
	assert_int(_host.kinds[_host.kinds.size() - 1]).is_equal(OrderSpec.Kind.RETURN)


func test_members_with_no_order_do_not_keep_form_alive() -> void:
	var q: Squad = _squad([2500.0, 2550.0, 2600.0], [100.0, 100.0, 100.0])
	var _a: bool = _step(q, 0)
	_v.heads.clear()                                                          # MOVE completed within the arrival radius
	var sent: int = _host.kinds.size()
	var _b: bool = _step(q, HZ)
	assert_int(_host.kinds.size()).is_equal(sent)                             # nobody re-ordered to the rally point
	assert_int(q.state).is_equal(Squad.State.INGRESS)
	var r: Squad = _squad([2500.0, 2550.0, 9000.0], [100.0, 100.0, 100.0])
	var _c: bool = _step(r, 0)
	_v.heads.clear()                                                          # the far one is back from refuelling
	sent = _host.kinds.size()
	var _d: bool = _step(r, HZ)
	assert_int(_host.kinds[sent]).is_equal(OrderSpec.Kind.MOVE)
	assert_bool(_host.ids[sent] == PackedInt32Array([3])).is_true()           # only it rejoins
	assert_int(r.state).is_equal(Squad.State.INGRESS)                         # and the ready check still ran


# AI-59: a ground member without an order could not get to the rally point (its MOVE failed): not ordered there again.
func test_a_ground_member_whose_move_failed_is_not_ordered_again() -> void:
	var q: Squad = _squad([2500.0, 2550.0, 9000.0], [100.0, 100.0, 100.0])
	_v.ground = PackedInt32Array([3])
	var _a: bool = _step(q, 0)
	_v.heads.clear()
	var sent: int = _host.kinds.size()
	var _b: bool = _step(q, HZ)
	for k: int in range(sent, _host.kinds.size()):
		assert_bool(_host.kinds[k] == OrderSpec.Kind.MOVE and _host.ids[k] == PackedInt32Array([3])).is_false()


func test_a_leader_behind_the_rally_point_does_not_abort_but_a_risk_rise_does() -> void:
	var q: Squad = _squad([5500.0, 5600.0], [100.0, 100.0])
	q.enter(Squad.State.INGRESS, 0)
	q.leader = 1
	_paint(_cells(_at(5500.0), q.rally, _cells(q.rally, q.target_pos, {})), 500.0)   # threat behind the rally point only
	var old_rule: float = _tmap.route_risk(_v.pos(1), q.target_pos, q.band)
	assert_float(old_rule).is_greater(_prm.abort_risk_mult * q.plan_risk + _prm.abort_risk_floor)
	assert_float(_run.rest_risk(q, _v, _tmap)).is_equal(q.plan_risk)
	var _a: bool = _step(q, HZ)
	assert_bool(q.aborted).is_false()
	assert_int(q.state).is_equal(Squad.State.INGRESS)
	var on_route: Dictionary[int, bool] = {}
	on_route[IntelKit.tables().cell_of(_at(1000.0), -1)] = true
	_paint(on_route, 500.0)                                                   # the planned route got hot
	var _b: bool = _step(q, 2 * HZ)
	assert_bool(q.aborted).is_true()
	assert_int(q.state).is_equal(Squad.State.EGRESS)
	assert_int(_run.stats_aborts).is_equal(1)
	assert_int(_run.stats_aborts_strike).is_equal(0)


func test_losses_above_the_fraction_abort_in_strike() -> void:
	var q: Squad = _squad([500.0, 600.0, 700.0], [100.0, 100.0, 100.0])
	q.enter(Squad.State.STRIKE, 0)
	q.leader = 1
	q.lost = _prm.abort_loss_frac * q.value0 + 1.0
	var _a: bool = _step(q, HZ)
	assert_bool(q.aborted).is_true()
	assert_int(q.state).is_equal(Squad.State.EGRESS)
	assert_int(_run.stats_aborts_strike).is_equal(1)


func test_states_time_out_while_no_order_is_accepted() -> void:
	_host.refuse = true
	var f: Squad = _squad([2500.0, 2600.0], [100.0, 100.0])
	var _a: bool = _step(f, 0)
	assert_int(f.state).is_equal(Squad.State.FORM)
	assert_bool(_step(f, _prm.form_ticks)).is_false()                         # nothing went out: DONE
	var i: Squad = _squad([2500.0, 2600.0], [100.0, 100.0])
	i.enter(Squad.State.INGRESS, 0)
	i.leader = 1
	var _b: bool = _step(i, _prm.ingress_ticks)
	assert_int(i.state).is_equal(Squad.State.EGRESS)
	var e: Squad = _squad([2500.0, 2600.0], [100.0, 100.0])
	e.enter(Squad.State.EGRESS, 0)
	e.leader = 1
	var _c: bool = _step(e, _prm.egress_ticks)
	assert_int(e.state).is_equal(Squad.State.EGRESS)                          # RETURN refused: retried
	assert_bool(_step(e, 2 * _prm.egress_ticks)).is_false()                   # then given up
	assert_int(e.state).is_equal(Squad.State.DONE)


# The interest cells the arc `a` -> `b` crosses (sampled every 50 m) that are not in `skip`.
func _cells(a: Vector3, b: Vector3, skip: Dictionary[int, bool]) -> Dictionary[int, bool]:
	var out: Dictionary[int, bool] = {}
	var n: int = ceili(a.angle_to(b) * Sphere.PLANET_RADIUS / 50.0)
	for i: int in n + 1:
		var c: int = IntelKit.tables().cell_of(Sphere.slerp_dir(a.normalized(), b.normalized(), float(i) / float(n)), -1)
		if not skip.has(c):
			out[c] = true
	return out


func _paint(cells: Dictionary[int, bool], dps: float) -> void:
	assert_bool(cells.is_empty()).is_false()
	for c: int in cells:
		_tmap.ch[ThreatMap.AIR_DECK * ThreatMap.CELLS + c] = dps
