extends GdUnitTestSuite
## NET-39 team_detail_test (04 s14): TEAM_DETAIL deltas reconstruct the client's state after 600 ticks of the canonical
## scene (ServerCanon: the 04 s4.5 counts on the perf_tick world, with team 0 producing, re-ordering and replenishing),
## and their average payload stays <= 300 B/s (04 s4.6 row), FULL included.

const TICKS: int = 600
const PERIOD: int = 15
const BYTES_PER_S_CAP: float = 300.0


## Two factories for team 0 (the perf world has none), then orders for a few units every 2 s and a production batch.
func _act(canon: ServerCanon, t: int, factories: PackedInt32Array) -> void:
	var w: SimWorld = canon.world.world
	if t % 60 != 0:
		return
	var own: PackedInt32Array = PackedInt32Array()
	for id: int in w.view().ships():
		if w.view().team(id) == 0 and own.size() < 6:
			var _a: bool = own.push_back(id)
	var to: Vector3 = CanonicalScene.base_dir(0).rotated(Vector3.UP, float(t) * 0.0002) * (Sphere.PLANET_RADIUS + 300.0)
	var _r: CommandResult = w.apply_command(Command.order(0, own, OrderSpec.make(OrderSpec.Kind.MOVE, 0, to)))
	var ship: int = WorldTestKit.def_id(&"dart")
	var _p: CommandResult = w.apply_command(Command.produce(0, factories[0], ship, 2))
	if t % 240 == 0:
		var roster: PackedInt32Array = PackedInt32Array([ship, 2 + floori(float(t) / 240.0) % 3])
		var _q: CommandResult = w.apply_command(Command.toggle_auto_replenish(0, factories[1], true, roster))


func test_deltas_reconstruct_the_state_after_600_ticks_within_300_bytes_per_second() -> void:
	var canon: ServerCanon = ServerCanon.new()
	assert_bool(canon.build()).is_true()
	var w: SimWorld = canon.world.world
	var factories: PackedInt32Array = PackedInt32Array()
	for def: StringName in [&"shipyard", &"vehicle_bay"]:
		var s: int = canon.world._put(def, 0, 0.0, 200.0 + 100.0 * float(factories.size()))
		var _a: bool = factories.push_back(w.store().id_of(s))
	var rig: TeamDetailRig = TeamDetailRig.new(w.view(), 0, WorldTestKit.content())
	var mid_bad: int = 0
	for k: int in TICKS:
		_act(canon, k, factories)
		canon.step(1)
		if k % PERIOD == 0 or k == TICKS - 1:
			rig.send(w.tick())
			if k % 150 == 0:
				mid_bad += rig.mismatches()
	assert_int(mid_bad).is_equal(0)
	assert_int(rig.mismatches()).is_equal(0)
	var per_s: float = float(rig.bytes) * 30.0 / float(TICKS)
	var us: PackedFloat32Array = rig.build_us
	us.sort()
	print("TEAM_DETAIL canonical: bytes=%d full=%d messages=%d bytes_per_s=%.0f delta_only_bytes_per_s=%.0f own_entities=%d" % [
			rig.bytes, rig.full_bytes, rig.messages, per_s, float(rig.bytes - rig.full_bytes) * 30.0 / float(TICKS),
			rig.own_ids().size()])
	print("PERF_REPORT name=test_team_detail.build p50_us=%.0f p95_us=%.0f" % [us[us.size() >> 1],
			us[floori(float(us.size()) * 0.95)]])
	assert_float(per_s).is_less_equal(BYTES_PER_S_CAP)
	# the run did exercise the change tracking
	assert_int(rig.messages).is_greater(10)
