extends GdUnitTestSuite
## NET-16 (04 s11.3; R0 C2-12, C3-08): every ProtocolValidator row has a positive and a negative case: V-ANY, V-OWN (incl.
## owner-only cancel), V-ORD (order_rules.json classes, towers ATTACK / HOLD / GUARD, altitude band, ghost), V-BLD (layout
## only), V-PRD (queue max 5), V-POS, V-REQ (10 s), V-TEAM, V-ADJ, V-DBG, V-INP. `strikes` is 1 exactly when the row says so.

const C := CommandResult.Code
const PLAYING: int = Protocol.SessionPhase.PLAYING

var _w: SimWorld
var _v: ProtocolValidator


func before_test() -> void:
	_w = WorldTestKit.world()
	_v = ProtocolValidator.new(_w, WorldTestKit.content())


func _chk(cmd: Command, slot: int = 0, team: int = 0, phase: int = PLAYING, at_tick: int = -1) -> int:
	cmd.player = slot
	cmd.tick = _w.tick() if at_tick < 0 else at_tick
	return _v.check(cmd, slot, team, _w.tick(), phase)


func _unit(def: StringName, owner: int, team: int, alt: float = 500.0, east: float = 0.0) -> int:
	return WorldTestKit.spawn(_w, def, owner, team, WorldTestKit.at(alt, east))


func _order(ids: Array[int], kind: OrderSpec.Kind, target: int = 0, point: Vector3 = Vector3.ZERO, flags: int = 0) -> Command:
	return Command.order(0, PackedInt32Array(ids), OrderSpec.make(kind, target, point, flags))


# region V-ANY

func test_any_player_must_be_the_link_slot() -> void:
	var cmd: Command = Command.release(0)
	cmd.tick = _w.tick()
	assert_int(_v.check(cmd, 1, 0, _w.tick(), PLAYING)).is_equal(C.REJECTED_MALFORMED)
	assert_int(_v.strikes).is_equal(1)
	assert_int(_chk(Command.set_adjutant(0, false, 0, 0))).is_equal(C.ACCEPTED)
	assert_int(_v.strikes).is_equal(0)


func test_any_tick_window_minus_90_to_plus_30() -> void:
	for _i: int in 100:
		_w.step()
	var t: int = _w.tick()
	var off: PackedInt32Array = PackedInt32Array([-90, 30, 0])
	for d: int in off:
		assert_int(_chk(Command.set_adjutant(0, false, 0, 0), 0, 0, PLAYING, t + d)).is_equal(C.ACCEPTED)
		assert_int(_v.strikes).is_equal(0)
	for d: int in PackedInt32Array([-91, 31]):
		assert_int(_chk(Command.set_adjutant(0, false, 0, 0), 0, 0, PLAYING, t + d)).is_equal(C.REJECTED_MALFORMED)
		assert_int(_v.strikes).is_equal(1)


func test_any_phase_other_than_playing_is_rejected_without_strike() -> void:
	var lobby: int = _chk(Command.release(0), 0, 0, Protocol.SessionPhase.LOBBY)
	assert_int(lobby).is_equal(C.REJECTED_PHASE)
	assert_int(_v.strikes).is_equal(0)
	assert_int(_chk(Command.release(0), 0, 0, Protocol.SessionPhase.ENDED)).is_equal(C.REJECTED_PHASE)


func test_any_pilot_input_and_oversize_payload_are_malformed() -> void:
	assert_int(_chk(Command.pilot(0, 1, PilotInput.new()))).is_equal(C.REJECTED_MALFORMED)
	assert_int(_v.strikes).is_equal(1)
	var big: Command = Command.set_adjutant(0, false, 0, 0)
	var _r: int = big.payload.resize(ProtocolValidator.PAYLOAD_MAX + 1)
	assert_int(_chk(big)).is_equal(C.REJECTED_MALFORMED)
	assert_int(_v.strikes).is_equal(1)

# endregion
# region V-OWN

func test_own_set_rally_is_team_shared_and_a_foreign_target_is_a_strike() -> void:
	var yard: int = _unit(&"shipyard", 0, 0, 0.0, 400.0)
	var enemy: int = _unit(&"shipyard", 1, 1, 0.0, 900.0)
	var rally: Command = Command.set_rally(0, yard, WorldTestKit.at(300.0, 100.0))
	assert_int(_chk(rally, 2, 0)).is_equal(C.ACCEPTED)                 # a teammate (the bot slot 2) may set it
	assert_int(_v.strikes).is_equal(0)
	assert_int(_chk(Command.set_rally(0, enemy, WorldTestKit.at(300.0)))).is_equal(C.REJECTED_NOT_OWNER)
	assert_int(_v.strikes).is_equal(1)
	assert_int(_chk(Command.set_rally(0, EntityId.make(99, 3), WorldTestKit.at(300.0)))).is_equal(C.REJECTED_DEAD)
	assert_int(_v.strikes).is_equal(0)


func test_own_cancel_build_is_owner_only_unless_the_owner_is_delegable() -> void:
	var site: int = _unit(&"pad", 0, 0, 0.0, 400.0)
	_w.store().flags[EntityId.slot(site)] |= EntityStore.F_BUILDING
	assert_int(_chk(CommandPayload.cancel_build(0, site))).is_equal(C.ACCEPTED)             # the placer
	var bot_site: int = _unit(&"pad", 2, 0, 0.0, 800.0)                                     # slot 2 is a bot
	assert_int(_chk(CommandPayload.cancel_build(0, bot_site))).is_equal(C.ACCEPTED)
	_w.add_player(3, 0, &"", PlayerTable.KIND_HUMAN)
	var human_site: int = _unit(&"pad", 3, 0, 0.0, 1200.0)
	assert_int(_chk(CommandPayload.cancel_build(0, human_site))).is_equal(C.REJECTED_NOT_OWNER)   # connected teammate
	assert_int(_v.strikes).is_equal(0)                                                      # not a strike
	_w.remove_player(3)
	assert_int(_chk(CommandPayload.cancel_build(0, human_site))).is_equal(C.ACCEPTED)             # disconnected owner
	assert_int(_chk(CommandPayload.cancel_build(1, site), 1, 1)).is_equal(C.REJECTED_NOT_OWNER)   # enemy team
	assert_int(_v.strikes).is_equal(1)


func test_own_cancel_produce_uses_the_queue_entry_owner() -> void:
	_w.add_player(3, 0, &"", PlayerTable.KIND_HUMAN)
	var yard: int = _unit(&"shipyard", 3, 0, 0.0, 400.0)
	var dart: int = WorldTestKit.def_id(&"dart")
	assert_int(_chk(CommandPayload.cancel_produce(3, yard, 0), 3)).is_equal(C.REJECTED_DEAD)    # empty queue
	assert_int(_w.apply_command(Command.produce(3, yard, dart, 2)).code).is_equal(C.ACCEPTED)
	_w.step()
	assert_int(_chk(CommandPayload.cancel_produce(3, yard, 1), 3)).is_equal(C.ACCEPTED)          # the queuer
	assert_int(_chk(CommandPayload.cancel_produce(0, yard, 0))).is_equal(C.REJECTED_NOT_OWNER)   # connected teammate
	assert_int(_v.strikes).is_equal(0)
	_w.remove_player(3)
	assert_int(_chk(CommandPayload.cancel_produce(0, yard, 0))).is_equal(C.ACCEPTED)             # owner disconnected

# endregion
# region V-ORD

func test_ord_layout_errors_are_malformed_strikes() -> void:
	var own: int = _unit(&"dart", 0, 0)
	var ok: Command = _order([own], OrderSpec.Kind.MOVE, 0, WorldTestKit.at(600.0, 900.0))
	assert_int(_chk(ok)).is_equal(C.ACCEPTED)
	assert_int(_chk(_order([own], OrderSpec.Kind.MOVE, 0, WorldTestKit.at(600.0), OrderSpec.FLAG_PREPEND))).is_equal(C.REJECTED_MALFORMED)
	assert_int(_v.strikes).is_equal(1)
	var haul: OrderSpec = OrderSpec.make(OrderSpec.Kind.MOVE)
	haul.haul_mode = OrderSpec.HaulMode.TOW                       # haul_mode only with HAUL
	assert_int(_chk(Command.order(0, PackedInt32Array([own]), haul))).is_equal(C.REJECTED_MALFORMED)
	var patrol: OrderSpec = OrderSpec.make(OrderSpec.Kind.PATROL)
	patrol.points = PackedVector3Array([WorldTestKit.at(500.0)])  # PATROL needs 2-8 points
	assert_int(_chk(Command.order(0, PackedInt32Array([own]), patrol))).is_equal(C.REJECTED_MALFORMED)
	var cut: Command = _order([own], OrderSpec.Kind.HOLD)
	cut.payload = cut.payload.slice(0, cut.payload.size() - 2)
	assert_int(_chk(cut)).is_equal(C.REJECTED_MALFORMED)
	var sys: Command = _order([own], OrderSpec.Kind.HOLD)
	sys.target = CommandValidator.SYSTEM                           # a client cannot forge the system marker
	assert_int(_chk(sys)).is_equal(C.REJECTED_MALFORMED)


func test_ord_reserved_and_disabled_kinds_are_invalid_strikes() -> void:
	var own: int = _unit(&"dart", 0, 0)
	for k: OrderSpec.Kind in [OrderSpec.Kind.PATROL_ROUTE, OrderSpec.Kind.ATTACK_VIA, OrderSpec.Kind.SUPPLY_DROP]:
		assert_int(_chk(_order([own], k))).is_equal(C.REJECTED_INVALID_ORDER)
		assert_int(_v.strikes).is_equal(1)


func test_ord_towers_accept_attack_hold_guard_only() -> void:
	var tower: int = _unit(&"autocannon_turret", 0, 0, 0.0, 300.0)
	var foe: int = _unit(&"dart", 1, 1, 500.0, 100.0)
	_w.store().visible_mask[EntityId.slot(foe)] |= 1
	assert_int(_chk(_order([tower], OrderSpec.Kind.ATTACK, foe))).is_equal(C.ACCEPTED)
	assert_int(_chk(_order([tower], OrderSpec.Kind.HOLD))).is_equal(C.ACCEPTED)
	assert_int(_chk(_order([tower], OrderSpec.Kind.GUARD, _unit(&"dart", 0, 0)))).is_equal(C.ACCEPTED)
	for k: OrderSpec.Kind in [OrderSpec.Kind.MOVE, OrderSpec.Kind.PATROL, OrderSpec.Kind.RETURN, OrderSpec.Kind.HARVEST_HERE]:
		var spec: OrderSpec = OrderSpec.make(k, 0, WorldTestKit.at(300.0) if k == OrderSpec.Kind.MOVE else Vector3.ZERO)
		if k == OrderSpec.Kind.PATROL:
			spec.points = PackedVector3Array([WorldTestKit.at(300.0), WorldTestKit.at(300.0, 200.0)])
		assert_int(_chk(Command.order(0, PackedInt32Array([tower]), spec))).is_equal(C.REJECTED_INVALID_ORDER)
		assert_int(_v.strikes).is_equal(1)
	var shipyard: int = _unit(&"shipyard", 0, 0, 0.0, 700.0)               # other structures accept no order at all
	assert_int(_chk(_order([shipyard], OrderSpec.Kind.HOLD))).is_equal(C.REJECTED_INVALID_ORDER)
	assert_int(_v.strikes).is_equal(1)


func test_ord_ids_must_be_alive_and_on_the_team() -> void:
	var own: int = _unit(&"dart", 0, 0)
	var enemy: int = _unit(&"dart", 1, 1, 500.0, 100.0)
	assert_int(_chk(_order([own, enemy], OrderSpec.Kind.HOLD))).is_equal(C.REJECTED_INVALID_ORDER)
	assert_int(_v.strikes).is_equal(1)                                        # a foreign unit is abuse
	assert_int(_chk(_order([EntityId.make(99, 3)], OrderSpec.Kind.HOLD))).is_equal(C.REJECTED_INVALID_ORDER)
	assert_int(_v.strikes).is_equal(0)                                        # a unit that just died is a race


func test_ord_points_must_lie_in_the_altitude_band() -> void:
	var own: int = _unit(&"dart", 0, 0)
	var high: Vector3 = WorldTestKit.at(Sphere.CEILING_HARD + 500.0)
	var low: Vector3 = WorldTestKit.at(Sphere.RELIEF_MIN - 500.0)
	assert_int(_chk(_order([own], OrderSpec.Kind.MOVE, 0, WorldTestKit.at(Sphere.CEILING_HARD - 10.0)))).is_equal(C.ACCEPTED)
	for p: Vector3 in [high, low, Vector3(INF, 0.0, 0.0)]:
		assert_int(_chk(_order([own], OrderSpec.Kind.MOVE, 0, p))).is_equal(C.REJECTED_INVALID_ORDER)
		assert_int(_v.strikes).is_equal(1)


func test_ord_attack_target_must_be_visible_or_a_fresh_ghost() -> void:
	for _i: int in 3:
		_w.step()
	var own: int = _unit(&"dart", 0, 0)
	var foe: int = _unit(&"dart", 1, 1, 500.0, 100.0)
	var atk: Command = _order([own], OrderSpec.Kind.ATTACK, foe)
	assert_int(_chk(atk)).is_equal(C.REJECTED_INVALID_ORDER)                  # hidden, never seen
	assert_int(_v.strikes).is_equal(0)                                        # no strike for ghosts
	_w.store().visible_mask[EntityId.slot(foe)] |= 1
	assert_int(_chk(atk)).is_equal(C.ACCEPTED)                                # visible now
	_w.store().visible_mask[EntityId.slot(foe)] = 0
	_v.ghosts.note(0, foe, _w.tick())
	assert_int(_chk(atk)).is_equal(C.ACCEPTED)                                # a fresh ghost (< 30 s)
	_v.ghosts.note(0, foe, _w.tick() - _v.ghosts.timeout_ticks)
	assert_int(_chk(atk)).is_equal(C.REJECTED_INVALID_ORDER)                  # a stale ghost
	assert_int(_v.strikes).is_equal(0)
	assert_int(_v.ghosts.timeout_ticks).is_equal(30 * WorldTestKit.content().rules.tick_hz)


func test_ord_observe_remembers_what_a_team_saw() -> void:
	var foe: int = _unit(&"dart", 1, 1, 500.0, 100.0)
	_w.step()
	_w.store().visible_mask[EntityId.slot(foe)] |= 1
	_v.observe(_w.tick(), PackedInt32Array([0]))
	assert_bool(_v.ghosts.is_fresh(0, foe, _w.tick())).is_true()
	assert_bool(_v.ghosts.is_fresh(1, foe, _w.tick())).is_false()
	assert_bool(_v.ghosts.is_fresh(0, foe, _w.tick() + _v.ghosts.timeout_ticks)).is_false()

# endregion
# region V-BLD, V-PRD

func test_bld_checks_layout_only_and_defers_placement() -> void:
	var pad: int = WorldTestKit.def_id(&"pad")
	assert_int(_chk(Command.build(0, pad, 1234, 1))).is_equal(C.ACCEPTED)       # Build.can_place runs inside apply_command
	assert_int(_chk(Command.build(0, pad, 1234, 4))).is_equal(C.REJECTED_MALFORMED)
	assert_int(_v.strikes).is_equal(1)
	assert_int(_chk(Command.build(0, WorldTestKit.def_id(&"dart"), 1234, 0))).is_equal(C.REJECTED_MALFORMED)
	assert_int(_chk(Command.build(0, WorldTestKit.def_id(&"core"), 1234, 0))).is_equal(C.REJECTED_MALFORMED)  # not buildable
	assert_int(_chk(Command.build(0, pad, 6 * Sphere.GRID_BUILD * Sphere.GRID_BUILD, 0))).is_equal(C.REJECTED_MALFORMED)
	var short: Command = Command.build(0, pad, 1, 0)
	short.payload = short.payload.slice(0, 6)
	assert_int(_chk(short)).is_equal(C.REJECTED_MALFORMED)


func test_prd_queue_max_5_count_and_factory_class() -> void:
	var yard: int = _unit(&"shipyard", 0, 0, 0.0, 400.0)
	var enemy_yard: int = _unit(&"shipyard", 1, 1, 0.0, 900.0)
	var dart: int = WorldTestKit.def_id(&"dart")
	assert_int(_chk(Command.produce(0, yard, dart, 5))).is_equal(C.ACCEPTED)
	assert_int(_chk(Command.produce(0, yard, dart, 6))).is_equal(C.REJECTED_INVALID_ORDER)
	assert_int(_chk(Command.produce(0, yard, dart, 0))).is_equal(C.REJECTED_INVALID_ORDER)
	assert_int(_chk(Command.produce(0, enemy_yard, dart, 1))).is_equal(C.REJECTED_INVALID_ORDER)
	assert_int(_chk(Command.produce(0, _unit(&"pad", 0, 0, 0.0, 700.0), dart, 1))).is_equal(C.REJECTED_INVALID_ORDER)
	assert_int(_v.strikes).is_equal(0)                                          # never a strike
	assert_int(_w.apply_command(Command.produce(0, yard, dart, 3)).code).is_equal(C.ACCEPTED)
	_w.step()
	assert_int(_chk(Command.produce(0, yard, dart, 2))).is_equal(C.ACCEPTED)    # 3 + 2 = 5
	assert_int(_chk(Command.produce(0, yard, dart, 3))).is_equal(C.REJECTED_INVALID_ORDER)   # 3 + 3 = 6 > 5

# endregion
# region V-POS, V-REQ, V-TEAM

func test_pos_possess_and_release() -> void:
	var own: int = _unit(&"dart", 0, 0)
	var enemy: int = _unit(&"dart", 1, 1, 500.0, 100.0)
	assert_int(_chk(Command.possess(0, EntityId.make(77, 1)))).is_equal(C.REJECTED_DEAD)
	assert_int(_chk(Command.possess(0, enemy))).is_equal(C.REJECTED_NOT_POSSESSABLE)
	assert_int(_v.strikes).is_equal(1)                                         # an enemy target is abuse
	assert_int(_chk(Command.possess(0, own))).is_equal(C.ACCEPTED)
	assert_int(_w.apply_command(Command.possess(0, own)).code).is_equal(C.ACCEPTED)
	_w.step()
	assert_int(_chk(Command.possess(2, own), 2, 0)).is_equal(C.REJECTED_ALREADY_POSSESSED)
	assert_int(_v.strikes).is_equal(0)
	var high: int = _unit(&"dart", 2, 0, WorldTestKit.content().rules.ceiling_hard_m - 10.0, 300.0)
	assert_int(_chk(Command.possess(2, high), 2, 0)).is_equal(C.REJECTED_UPLINK)
	assert_int(_chk(Command.release(0))).is_equal(C.ACCEPTED)                  # slot 0 holds `own`
	assert_int(_chk(Command.release(2), 2, 0)).is_equal(C.REJECTED_DEAD)       # slot 2 holds nothing
	assert_int(_chk(CommandPayload.simple(0, Command.Kind.RELEASE, high))).is_equal(C.REJECTED_NOT_OWNER)


func _hold(slot: int, id: int) -> void:
	assert_int(_w.apply_command(Command.possess(slot, id)).code).is_equal(C.ACCEPTED)
	_w.step()


## A REQUEST_POSSESS that passes the validator and is accepted by the sim (what ServerIngress does).
func _request_accepted(slot: int, ship: int) -> void:
	var cmd: Command = CommandPayload.simple(slot, Command.Kind.REQUEST_POSSESS, ship)
	assert_int(_chk(cmd, slot, 0)).is_equal(C.ACCEPTED)
	assert_int(_w.apply_command(cmd).code).is_equal(C.ACCEPTED)
	_v.on_accepted(cmd, _w.tick())


func test_req_request_and_handover_need_a_fresh_request() -> void:
	var ship: int = _unit(&"dart", 0, 0)
	_hold(0, ship)
	var hz: int = WorldTestKit.content().rules.tick_hz
	assert_int(_chk(Command.possess(2, ship), 2, 0)).is_equal(C.REJECTED_ALREADY_POSSESSED)
	_request_accepted(2, ship)
	assert_int(_chk(CommandPayload.simple(0, Command.Kind.REQUEST_POSSESS, ship))).is_equal(C.REJECTED_NO_RIGHTS)   # own unit
	var give: Command = CommandPayload.handover(0, ship, 2)
	assert_int(_chk(give)).is_equal(C.ACCEPTED)                                                # the requester asked
	_v.on_accepted(give, _w.tick())
	assert_int(_chk(CommandPayload.handover(0, ship, 2))).is_equal(C.REJECTED_NO_RIGHTS)       # consumed: a repeat is a race
	assert_int(_v.strikes).is_equal(0)
	assert_int(_chk(CommandPayload.handover(2, ship, 0), 2, 0)).is_equal(C.REJECTED_NO_RIGHTS)  # not the pilot
	_request_accepted(2, ship)
	var late: int = _w.tick() + 10 * hz + 1
	var cmd: Command = CommandPayload.handover(0, ship, 2)
	cmd.tick = late
	assert_int(_v.check(cmd, 0, 0, late, PLAYING)).is_equal(C.REJECTED_NO_RIGHTS)             # older than 10 s
	assert_int(_v.strikes).is_equal(0)                                                          # a UI race, not abuse
	var edge: Command = CommandPayload.handover(0, ship, 2)
	edge.tick = _w.tick() + 10 * hz
	assert_int(_v.check(edge, 0, 0, _w.tick() + 10 * hz, PLAYING)).is_equal(C.ACCEPTED)       # exactly 10 s still counts


func test_req_a_rejected_request_leaves_no_record_and_a_released_pilot_clears_it() -> void:
	var ship: int = _unit(&"dart", 0, 0)
	_hold(0, ship)
	var req: Command = CommandPayload.simple(2, Command.Kind.REQUEST_POSSESS, ship)
	assert_int(_chk(req, 2, 0)).is_equal(C.ACCEPTED)                           # validator ok, but never reported accepted
	assert_int(_chk(CommandPayload.handover(0, ship, 2))).is_equal(C.REJECTED_NO_RIGHTS)
	assert_int(_v.strikes).is_equal(1)                                         # nothing was recorded: forged
	_request_accepted(2, ship)
	var rel: Command = Command.release(0)
	assert_int(_w.apply_command(rel).code).is_equal(C.ACCEPTED)
	_v.on_accepted(rel, _w.tick())
	_w.step()
	_hold(0, ship)                                                             # the pilot changed in between
	assert_int(_chk(CommandPayload.handover(0, ship, 2))).is_equal(C.REJECTED_NO_RIGHTS)
	assert_int(_v.strikes).is_equal(0)                                         # stale, not forged
	_v.observe(_w.tick(), PackedInt32Array([0]))
	assert_int(_v._req_from.size()).is_equal(0)                                # pruned


func test_req_handover_to_a_stranger_or_the_enemy_is_refused() -> void:
	var ship: int = _unit(&"dart", 0, 0)
	_hold(0, ship)
	var enemy: int = _unit(&"dart", 1, 1, 500.0, 100.0)
	assert_int(_chk(CommandPayload.simple(2, Command.Kind.REQUEST_POSSESS, enemy), 2, 0)).is_equal(C.REJECTED_NO_RIGHTS)
	assert_int(_v.strikes).is_equal(0)                                                          # 04 V-REQ: no strike
	assert_int(_chk(CommandPayload.handover(0, ship, 1))).is_equal(C.REJECTED_NO_RIGHTS)       # slot 1 is the other team
	assert_int(_chk(CommandPayload.handover(0, ship, 6))).is_equal(C.REJECTED_NO_RIGHTS)       # an open slot


func test_team_surrender_needs_a_connected_human_after_the_minimum() -> void:
	var mr: MatchRulesDef = WorldTestKit.content().match_rules
	var saved: float = mr.surrender_min_s
	assert_int(_chk(CommandPayload.simple(0, Command.Kind.SURRENDER, 0))).is_equal(C.REJECTED_PHASE)           # before surrender_min_s (600 s)
	assert_int(_v.strikes).is_equal(0)
	mr.surrender_min_s = 0.0
	assert_int(_chk(CommandPayload.simple(0, Command.Kind.SURRENDER, 0))).is_equal(C.ACCEPTED)
	assert_int(_chk(CommandPayload.simple(2, Command.Kind.SURRENDER, 0), 2, 0)).is_equal(C.REJECTED_NO_RIGHTS)   # a bot cannot vote
	var junk: Command = CommandPayload.simple(0, Command.Kind.SURRENDER, 0)
	junk.payload = PackedByteArray([1])
	assert_int(_chk(junk)).is_equal(C.REJECTED_MALFORMED)
	assert_int(_v.strikes).is_equal(1)
	mr.surrender_min_s = saved

# endregion
# region V-ADJ, V-DBG

# SC-49 set_adjutant_validation (05 s11.2).
func test_sc49_set_adjutant_validation() -> void:
	_v.adjutant_policy = &"economy"                                    # pvp_1v1
	for profile: int in 3:                                             # no "Auto economy" tag: nothing may be enabled
		assert_int(_chk(Command.set_adjutant(0, true, profile, 15))).is_equal(C.REJECTED_NO_RIGHTS)
		assert_int(_v.strikes).is_equal(0)
	_v.set_auto_economy(0, true)
	assert_int(_chk(Command.set_adjutant(0, true, 0, 15))).is_equal(C.REJECTED_NO_RIGHTS)
	assert_int(_chk(Command.set_adjutant(0, true, 1, 15))).is_equal(C.REJECTED_NO_RIGHTS)
	assert_int(_chk(Command.set_adjutant(0, true, 2, 15))).is_equal(C.ACCEPTED)
	_v.set_auto_economy(0, false)
	assert_int(_chk(Command.set_adjutant(0, true, 2, 15))).is_equal(C.REJECTED_NO_RIGHTS)
	_v.adjutant_policy = &"full"                                       # skirmish
	assert_int(_chk(Command.set_adjutant(0, true, 0, 7))).is_equal(C.ACCEPTED)
	assert_int(_chk(Command.set_adjutant(0, true, 1, 7))).is_equal(C.REJECTED_NO_RIGHTS)


func test_adj_layout_and_policy() -> void:
	assert_int(_chk(Command.set_adjutant(0, true, 0, 3))).is_equal(C.ACCEPTED)
	for bad: PackedByteArray in [PackedByteArray([2, 0, 0]), PackedByteArray([1, 3, 0]), PackedByteArray([1, 0, 16]), PackedByteArray([1, 0])]:
		var c: Command = Command.set_adjutant(0, true, 0, 0)
		c.payload = bad
		assert_int(_chk(c)).is_equal(C.REJECTED_MALFORMED)
		assert_int(_v.strikes).is_equal(1)
	_v.adjutant_policy = &"economy"                                    # pvp_*: only profile 2
	assert_int(_chk(Command.set_adjutant(0, true, 1, 0))).is_equal(C.REJECTED_NO_RIGHTS)
	assert_int(_v.strikes).is_equal(0)
	_v.set_auto_economy(0, true)
	assert_int(_chk(Command.set_adjutant(0, true, 2, 1))).is_equal(C.ACCEPTED)
	assert_int(_chk(Command.set_adjutant(0, false, 0, 0))).is_equal(C.ACCEPTED)      # turning it off is always fine
	_v.ranked = true                                                    # the ranked ladder: none
	assert_int(_chk(Command.set_adjutant(0, true, 2, 1))).is_equal(C.REJECTED_NO_RIGHTS)
	_v.ranked = false
	_v.adjutant_policy = &"off"
	assert_int(_chk(Command.set_adjutant(0, true, 2, 1))).is_equal(C.REJECTED_NO_RIGHTS)


func test_dbg_only_on_local_links_with_the_rule() -> void:
	var spawn: Command = CommandPayload.debug_set(0, EntityId.make(3, 9), CommandPayload.SET_KILL, 0.0)
	spawn.tick = _w.tick()
	_v.debug_commands = false
	assert_int(_v.check(spawn, 0, 0, _w.tick(), PLAYING, false)).is_equal(C.REJECTED_NO_RIGHTS)
	assert_int(_v.strikes).is_equal(1)                                  # a remote link
	assert_int(_v.check(spawn, 0, 0, _w.tick(), PLAYING, true)).is_equal(C.REJECTED_NO_RIGHTS)
	assert_int(_v.strikes).is_equal(0)                                  # local but the rule is off
	_v.debug_commands = true
	assert_int(_v.check(spawn, 0, 0, _w.tick(), PLAYING, true)).is_equal(C.ACCEPTED)
	assert_int(_v.check(spawn, 0, 0, _w.tick(), PLAYING, false)).is_equal(C.REJECTED_NO_RIGHTS)
	assert_int(_v.strikes).is_equal(1)

# endregion
# region V-INP

func _input_packet(base: int, reserved: int) -> PackedByteArray:
	var list: Array[PilotInput] = [PilotInput.new()]
	var b: PackedByteArray = InputCodec.encode(0, base, 0, list, 1)
	b[InputCodec.HEADER_BYTES + 5] = reserved
	return b


func test_inp_reserved_bytes_cost_one_strike_per_100_bad_packets() -> void:
	var buf: InputBuffer = InputBuffer.new()
	buf.begin_epoch(0)
	assert_int(buf.submit(_input_packet(1, 0), 0)).is_equal(1)             # clean: stored
	for i: int in 99:
		assert_int(buf.submit(_input_packet(2 + i, 1), 0)).is_equal(-1)    # byte 5 non-zero: refused whole
	assert_int(_v.input_strikes(0, buf)).is_equal(0)
	assert_int(buf.submit(_input_packet(200, 0x80), 0)).is_equal(-1)       # byte 5 again, the 100th bad packet
	assert_int(_v.input_strikes(0, buf)).is_equal(1)
	assert_int(_v.input_strikes(0, buf)).is_equal(0)                       # reported once
	var b6: PackedByteArray = _input_packet(300, 0)
	b6[InputCodec.HEADER_BYTES + 6] = 9                                    # byte 6
	assert_int(buf.submit(b6, 0)).is_equal(-1)
	assert_int(_v.input_strikes(77, buf)).is_equal(1)                     # another connection on the slot counts from its own base
	_v.forget_connection(77)

# endregion
