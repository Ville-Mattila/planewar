extends GdUnitTestSuite
## GD-57 (R0 B.34 A-169): `SimView.team_owed(team)` = the Ore (x) and Ice (y) the sim will still charge for the team's QUEUED
## construction sites (sim/build B7: paid when assembly starts) and unstarted factory queue items (sim/production P2), each
## priced exactly as charged, with the Doctrine of the slot it charges. Derived (no state, S4 identical), team-wide, zero for an
## invalid team and on the base view. `stockpile - owed` (what AI-52 reads as available) is unchanged by a payment.

const K := preload("res://test/unit/sim/economy_test_kit.gd")
const C := CommandResult.Code
const INCOME_EPS: float = 1.0     ## the Core trickle credits at most one Ore in a tick

var _content: ContentSet
var _wd: WorldDefs


func before_test() -> void:
	_content = WorldTestKit.content()
	_wd = WorldDefs.new(_content)


func _owed(w: SimWorld, team: int = 0) -> Vector2:
	return w.view().team_owed(team)


## Stockpile minus owed per resource: what AI-52 reads as available.
func _avail(w: SimWorld, team: int = 0) -> Vector2:
	var s: Vector3 = w.view().stockpile(team)
	return Vector2(s.x, s.y) - _owed(w, team)


func _cost(slot: int, doctrine: StringName, id: StringName) -> Vector2:
	var ok: bool = _wd.resolve(slot, doctrine)
	assert(ok or doctrine == &"")
	var c: Vector2i = _wd.cost(slot, K.def(id))
	return Vector2(c.x, c.y)


func _place_site(w: SimWorld, player: int, id: StringName, metres: float) -> int:
	var s: int = EntityId.slot(w.economy().build.stamp(player, K.def(id), K.cell_west(metres), 0, false))   # unvalidated: the pool is drained
	assert(s > 0)
	w.economy().construction.enrol(s)
	return s


func _drain(w: SimWorld, team: int) -> void:
	var st: Vector3 = w.view().stockpile(team)
	assert(w.economy().economy.try_spend(team, int(st.x), int(st.y)))


func _two_doctrine_world() -> SimWorld:
	var w: SimWorld = SimWorld.new(_content)
	var map: MapDef = MapDef.new()
	map.id = &""
	var res: Result = w.load_map(map, 7, WorldTestKit.rules())
	assert(res.ok, res.message)
	w.add_player(0, 0, &"foundry", PlayerTable.KIND_HUMAN)
	w.add_player(1, 0, &"bulwark", PlayerTable.KIND_HUMAN)
	w.add_player(2, 1, &"", PlayerTable.KIND_HUMAN)
	assert(w.spawn_start_kit(0, Vector3.RIGHT, Vector3.UP))
	return w


func test_invalid_team_and_the_base_view_owe_zero() -> void:
	var w: SimWorld = K.solo_world()
	for t: int in [-1, PlayerTable.TEAMS, 99]:
		assert_vector(_owed(w, t)).is_equal(Vector2.ZERO)
	assert_vector(SimView.new().team_owed(0)).is_equal(Vector2.ZERO)
	assert_vector(_owed(w, 0)).is_equal(Vector2.ZERO)                         # nothing queued at the start


func test_a_queued_site_rises_by_its_cost_when_placed_and_falls_when_assembly_starts() -> void:
	var w: SimWorld = K.solo_world()
	var solar: Vector2 = _cost(0, &"", &"solar_array")
	assert_float(solar.x).is_greater(0.0)
	for m: float in [250.0, 330.0]:                                           # the two base slots
		assert_int(K.code(w, Command.build(0, K.def(&"solar_array"), K.cell_west(m), 0))).is_equal(C.ACCEPTED)
	var _e: Array[SimEvent] = K.run(w, 1)
	assert_vector(_owed(w)).is_equal(Vector2.ZERO)                            # both started and paid in their own tick
	assert_int(K.code(w, Command.build(0, K.def(&"solar_array"), K.cell_west(410.0), 0))).is_equal(C.ACCEPTED)
	assert_vector(_owed(w)).is_equal(Vector2.ZERO)                            # a command not yet applied owes nothing (S1)
	var before: Vector2 = _avail(w)
	_e = K.run(w, 1)
	assert_vector(_owed(w)).is_equal(solar)                                   # QUEUED behind two assemblies: the resolved cost
	assert_float(_avail(w).x).is_equal_approx(before.x - solar.x, INCOME_EPS)    # the pool is not yet charged: available falls
	var first: int = w.economy().construction.state.find(Construction.State.ASSEMBLING)
	var held: Vector2 = _avail(w)
	var ore: float = w.view().stockpile(0).x
	assert_int(K.code(w, CommandPayload.cancel_build(0, w.store().id_of(first)))).is_equal(C.ACCEPTED)
	_e = K.run(w, 1)                                                          # the cancel frees a slot; the queued site pays and starts
	assert_vector(_owed(w)).is_equal(Vector2.ZERO)
	var refund: float = float(floori(solar.x * _content.economy.cancel_refund_assembly))
	assert_float(w.view().stockpile(0).x).is_equal_approx(ore - solar.x + refund, INCOME_EPS)       # charged, less the refund
	assert_float(_avail(w).x).is_equal_approx(held.x + refund, INCOME_EPS)    # available changes by the refund only
	assert_float(_avail(w).y).is_equal(held.y)


func test_a_queue_item_owes_until_it_starts_with_available_unchanged() -> void:
	var w: SimWorld = K.solo_world()
	var yard: int = w.store().id_of(K.find(w, &"shipyard"))
	var _hangar: int = w.economy().build.stamp(0, K.def(&"hangar"), K.cell_west(300.0), 0, true)   # the Bomber's tech
	var bomber: Vector2 = _cost(0, &"", &"bomber")
	assert_float(bomber.y).is_greater(0.0)                                    # an Ice price, so y is tested
	assert_int(K.code(w, Command.produce(0, yard, K.def(&"lancer"), 1))).is_equal(C.ACCEPTED)
	assert_int(K.code(w, Command.produce(0, yard, K.def(&"bomber"), 1))).is_equal(C.ACCEPTED)
	assert_vector(_owed(w)).is_equal(Vector2.ZERO)
	var _e: Array[SimEvent] = K.run(w, 1)
	assert_vector(_owed(w)).is_equal(bomber)                                  # the Lancer paid at its start; the Bomber owes
	var ticks: int = 0
	while _owed(w) != Vector2.ZERO and ticks < 4000:
		var avail: Vector2 = _avail(w)
		var owed: Vector2 = _owed(w)
		_e = K.run(w, 1)
		ticks += 1
		if _owed(w) != owed:                                                  # the tick the second item started
			assert_vector(owed - _owed(w)).is_equal(bomber)
			assert_float(_avail(w).x).is_equal_approx(avail.x, INCOME_EPS)    # unchanged apart from income
			assert_float(_avail(w).y).is_equal(avail.y)
	assert_vector(_owed(w)).is_equal(Vector2.ZERO)
	assert_int(ticks).is_less(4000)


func test_two_slots_of_one_team_are_priced_with_their_own_doctrines() -> void:
	var w: SimWorld = _two_doctrine_world()
	var yard: int = w.store().id_of(K.find(w, &"shipyard"))
	var dart0: Vector2 = _cost(0, &"foundry", &"dart")
	var dart1: Vector2 = _cost(1, &"bulwark", &"dart")
	assert_vector(dart0).is_not_equal(dart1)                                  # the doctrines really price a Dart differently
	assert_int(K.code(w, Command.produce(0, yard, K.def(&"dart"), 2))).is_equal(C.ACCEPTED)
	assert_int(K.code(w, Command.produce(1, yard, K.def(&"dart"), 1))).is_equal(C.ACCEPTED)
	var _e: Array[SimEvent] = K.run(w, 1)
	assert_vector(_owed(w)).is_equal(dart0 + dart1)                           # head paid; slot 0's second Dart and slot 1's Dart owe
	_drain(w, 0)
	var reactor0: Vector2 = _cost(0, &"foundry", &"reactor")
	var reactor1: Vector2 = _cost(1, &"bulwark", &"reactor")
	assert_vector(reactor0).is_not_equal(reactor1)
	var s0: int = _place_site(w, 0, &"reactor", 250.0)
	var s1: int = _place_site(w, 1, &"reactor", 330.0)
	_e = K.run(w, 1)                                                          # nothing on hand: both stay QUEUED
	assert_int(w.economy().construction.state[s0]).is_equal(Construction.State.QUEUED)
	assert_vector(_owed(w)).is_equal(dart0 + dart1 + reactor0 + reactor1)
	assert_vector(_owed(w, 1)).is_equal(Vector2.ZERO)                         # team 1 owes nothing: owed is per team
	_drain(w, 1)
	var s2: int = _place_site(w, 2, &"solar_array", 900.0)
	_e = K.run(w, 1)
	assert_int(w.economy().construction.state[s2]).is_equal(Construction.State.QUEUED)
	assert_vector(_owed(w, 1)).is_equal(_cost(2, &"", &"solar_array"))
	assert_vector(_owed(w)).is_equal(dart0 + dart1 + reactor0 + reactor1)


func test_a_cancelled_site_or_item_leaves_the_sum() -> void:
	var w: SimWorld = _two_doctrine_world()
	var yard: int = w.store().id_of(K.find(w, &"shipyard"))
	assert_int(K.code(w, Command.produce(0, yard, K.def(&"dart"), 1))).is_equal(C.ACCEPTED)
	assert_int(K.code(w, Command.produce(1, yard, K.def(&"dart"), 2))).is_equal(C.ACCEPTED)
	var _e: Array[SimEvent] = K.run(w, 1)                                      # queue: p0 (paid), p1, p1
	_drain(w, 0)
	var s1: int = _place_site(w, 1, &"reactor", 330.0)
	_e = K.run(w, 1)
	var dart1: Vector2 = _cost(1, &"bulwark", &"dart")
	var reactor1: Vector2 = _cost(1, &"bulwark", &"reactor")
	assert_vector(_owed(w)).is_equal(dart1 * 2.0 + reactor1)
	assert_int(K.code(w, CommandPayload.cancel_build(1, w.store().id_of(s1)))).is_equal(C.ACCEPTED)
	_e = K.run(w, 1)
	assert_vector(_owed(w)).is_equal(dart1 * 2.0)
	assert_int(K.code(w, CommandPayload.cancel_produce(1, yard, 2))).is_equal(C.ACCEPTED)
	_e = K.run(w, 1)
	assert_vector(_owed(w)).is_equal(dart1)
	assert_int(K.code(w, CommandPayload.cancel_produce(1, yard, 1))).is_equal(C.ACCEPTED)
	_e = K.run(w, 1)
	assert_vector(_owed(w)).is_equal(Vector2.ZERO)


func test_the_value_is_identical_after_an_s4_save_and_restore() -> void:
	var a: SimWorld = _two_doctrine_world()
	var yard: int = a.store().id_of(K.find(a, &"shipyard"))
	assert_int(K.code(a, Command.produce(0, yard, K.def(&"lancer"), 1))).is_equal(C.ACCEPTED)
	assert_int(K.code(a, Command.produce(0, yard, K.def(&"scout"), 1))).is_equal(C.ACCEPTED)
	assert_int(K.code(a, Command.produce(1, yard, K.def(&"dart"), 1))).is_equal(C.ACCEPTED)
	var _e: Array[SimEvent] = K.run(a, 1)
	_drain(a, 0)
	var _s: int = _place_site(a, 1, &"reactor", 330.0)
	_e = K.run(a, 5)
	assert_vector(_owed(a)).is_not_equal(Vector2.ZERO)
	var b: SimWorld = SimWorld.deserialize(a.serialize(), _content, null)
	assert_object(b).is_not_null()
	for t: int in 2:
		assert_vector(_owed(b, t)).is_equal(_owed(a, t))
	_e = K.run(a, 30)
	_e = K.run(b, 30)
	assert_vector(_owed(b)).is_equal(_owed(a))


func test_the_accessor_allocates_nothing_beyond_its_value_and_is_cheap_on_the_full_scene() -> void:
	var w: SimWorld = K.solo_world()
	var yard: int = w.store().id_of(K.find(w, &"shipyard"))
	assert_int(K.code(w, Command.produce(0, yard, K.def(&"dart"), 3))).is_equal(C.ACCEPTED)
	var _e: Array[SimEvent] = K.run(w, 2)
	var v: SimView = w.view()
	var before: int = Performance.get_monitor(Performance.OBJECT_COUNT) as int
	var sum: Vector2 = Vector2.ZERO
	for _i: int in 1000:
		sum += v.team_owed(0)
	assert_int(Performance.get_monitor(Performance.OBJECT_COUNT) as int).is_equal(before)   # no object per call
	assert_float(sum.x).is_greater(0.0)
