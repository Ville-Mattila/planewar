extends GdUnitTestSuite
## NET-15 acceptance rows on possessed units, end to end through ServerSession over LocalTransport (COMMAND POSSESS,
## INPUT with the server's possession epoch, the real FrameFiller / SnapshotCodec / ClientSession / NetSimView):
## - R0 B.32 A-156: a possessed Siege Crawler slews its barrel up then down; three clients (the possessor, an enemy
##   with a Dart over it, a teammate without a unit) see zero MALFORMED decodes, and on the possessor, which holds the
##   Crawler at tier A, NetSimView.barrel_elevation stays within one quantum of LocalSimView on every tick it is known.
## - GD-46 follow-up: a possessed Scout boosts once; NetSimView.boost_cooldown01 is within 1/63 of LocalSimView's at five
##   points of the cycle (ready, mid-boost, early / mid / late cooldown), on every tick in between, and never 0 while the
##   sim is in COOLDOWN.


func _possess(rig: ServerRig, k: int, id: int) -> void:
	var _seq: int = rig.clients[k].send_command(Command.possess(rig.slots[k], id))
	for _i: int in 10:
		rig.step()
		if rig.session.possessed_of(rig.slots[k]) == id:
			return


func test_a_slewed_crawler_decodes_everywhere_and_tracks_within_one_quantum_at_tier_a() -> void:
	var w: SimWorld = WorldTestKit.world()
	var crawler: int = BarrelTestKit.crawler(w)
	var dir: Vector3 = w.view().pos(crawler).normalized()
	var _d: int = WorldTestKit.spawn(w, &"dart", 1, 1, dir * (Sphere.PLANET_RADIUS + 250.0), Vector3(0.0, 0.0, 30.0))
	var rig: ServerRig = ServerRig.new(w, WorldTestKit.content())
	var own: ClientSession = rig.add_client(0, 0)
	var _e: ClientSession = rig.add_client(1, 1)
	var _m: ClientSession = rig.add_client(2, 0)
	assert_int(rig.join_all()).is_less(20)
	_possess(rig, 0, crawler)
	assert_int(rig.session.possessed_of(0)).is_equal(crawler)
	var defs: NetDefs = NetDefs.new(WorldTestKit.content())
	var d: int = w.view().def_id(crawler)
	var quantum: float = (defs.barrel_hi[d] - defs.barrel_lo[d]) / float(Codec.BARREL_LEVELS)
	var local: SimView = w.view()
	var peer: ServerPeer = rig.session.peer_of_slot(0)
	var checked: int = 0
	var peak: float = 0.0
	for t: int in 120:
		var input: PilotInput = PilotInput.new()
		input.pitch = 1.0 if t < 75 else -0.5
		rig.send_input(0, input)
		rig.step()
		assert_int(peer.interest.tier_of(EntityId.slot(crawler))).is_equal(InterestClient.Tier.A)
		var v: NetSimView = own.view()
		v.sample(float(w.tick()))
		if v.alive(crawler) and not v.field_unknown(crawler, &"barrel_elevation"):
			assert_float(absf(v.barrel_elevation(crawler) - local.barrel_elevation(crawler))).is_less_equal(quantum)
			checked += 1
		peak = maxf(peak, local.barrel_elevation(crawler))
	assert_int(checked).is_greater(100)
	assert_float(peak).is_greater(deg_to_rad(15.0))
	assert_int(rig.total_malformed()).is_equal(0)
	for cs: ClientSession in rig.clients:
		assert_int(cs.snapshots_ok).is_greater(100)
	assert_bool(rig.clients[1].view().alive(crawler)).is_true()      # the enemy holds it too (B / C: barrel cleared)


func test_boost_cooldown_on_the_client_tracks_the_sim_through_a_whole_cycle() -> void:
	var w: SimWorld = WorldTestKit.world()
	var scout: int = WorldTestKit.spawn(w, &"scout", 0, 0, WorldTestKit.at(600.0, 0.0), Vector3(0.0, 80.0, 0.0))
	var rig: ServerRig = ServerRig.new(w, WorldTestKit.content())
	var cs: ClientSession = rig.add_client(0, 0)
	assert_int(rig.join_all()).is_less(20)
	_possess(rig, 0, scout)
	assert_int(rig.session.possessed_of(0)).is_equal(scout)
	var local: SimView = w.view()
	var step: float = 1.0 / 63.0
	var worst: float = 0.0
	var compared: int = 0
	var points: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0])   # ready, active, cooldown > 0.8, 0.4-0.6, < 0.1
	var boost_tick: int = -1
	for t: int in 820:
		var press: bool = t >= 20 and boost_tick < 0
		rig.send_input(0, ServerRig.hold_altitude(local, scout, 600.0, PilotInput.BOOST if press else 0))
		rig.step()
		assert_bool(local.alive(scout)).is_true()
		if boost_tick < 0 and local.boost_state(scout) == PilotBlock.Boost.ACTIVE:
			boost_tick = t
		var net: NetSimView = cs.view()
		if net.own_index() < 0 or cs.decoder.pilot_tick != w.tick():
			continue
		var a: float = local.boost_cooldown01(scout)
		var b: float = net.boost_cooldown01(scout)
		var phase: int = local.boost_state(scout)
		assert_int(net.boost_state(scout)).is_equal(phase)
		worst = maxf(worst, absf(a - b))
		compared += 1
		if phase == PilotBlock.Boost.COOLDOWN:
			assert_float(b).is_greater(0.0)
		_tally(points, phase, a, b, step)
	assert_int(boost_tick).is_greater(0)
	assert_int(compared).is_greater(700)
	assert_float(worst).is_less_equal(step)
	for k: int in points.size():
		assert_int(points[k]).is_greater(0)
	assert_int(local.boost_state(scout)).is_equal(PilotBlock.Boost.READY)  # the cycle completed
	assert_int(rig.total_malformed()).is_equal(0)


## Counts the comparisons (each within one 1/63 step) at the five named points of the cycle.
static func _tally(points: PackedInt32Array, phase: int, a: float, b: float, step: float) -> void:
	if absf(a - b) > step:
		return
	if phase == PilotBlock.Boost.READY:
		points[0] += 1
	elif phase == PilotBlock.Boost.ACTIVE:
		points[1] += 1
	elif a > 0.8:
		points[2] += 1
	elif a > 0.4 and a < 0.6:
		points[3] += 1
	elif a < 0.1:
		points[4] += 1
