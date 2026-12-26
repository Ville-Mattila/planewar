extends GdUnitTestSuite
## NET-67: every remote shot shows exactly once on the client. (a) LocalTransport at TARGET, through EventRouter's
## batches and HITs; (b) a ServerSession with ENet and WebSocket clients on loopback (DualListenerRig).

const SHOOT_TICKS: int = 300
const DRAIN_TICKS: int = 120
const SHIPS: int = 3
const DUAL_TICKS: int = 150

var _drawn: Dictionary[int, int] = {}       ## key -> the read it was last drawn in
var _reads: int = 0
var _again: int = 0                         ## keys drawn after they had gone, or twice in one read
var _p: PackedVector3Array = PackedVector3Array()
var _v: PackedVector3Array = PackedVector3Array()
var _info: PackedInt32Array = PackedInt32Array()


static func _key(shooter: int, seed_value: int, tick: int) -> int:
	return shooter | (seed_value << 16) | (tick << 24)


func _read(view: NetSimView) -> void:
	_reads += 1
	var n: int = view.read_shots(_p, _v, _info)
	for k: int in n:
		var row: int = k * NetSimView.SHOT_STRIDE
		var key: int = _key(_info[row], _info[row + 1], _info[row + 2])
		if _drawn.has(key) and _drawn[key] != _reads - 1:
			_again += 1
		_drawn[key] = _reads


static func _keys_of(bytes: PackedByteArray, into: Dictionary[int, int]) -> void:
	var s: ShotBuffer = ShotBuffer.new()
	if ProjectileBatch.decode(bytes, s) < 0:
		return
	for i: int in s.count:
		into[_key(s.shooter[i], s.seed_byte[i], s.tick)] = s.tick


## Notes each new projectile's shot key, then the keys the last step's collision stopped on the ground.
static func _grounded_of(w: SimWorld, fired: Dictionary[int, int], grounded: Dictionary[int, int]) -> void:
	var ps: ProjectileStore = w.projectiles()
	for c: int in w.collision.contact_count:
		if w.collision.c_kind[c] == Collision.C_GROUND and fired.has(w.collision.c_a[c]):
			grounded[fired[w.collision.c_a[c]]] = 1
	for i: int in ps.live:
		var id: int = ps.id_of(i)
		if not fired.has(id):
			fired[id] = _key(EntityId.slot(ps.shooter[i]), i & 0xFF, w.tick())


func test_target_link_shows_every_shot_once_and_removes_hit_ones() -> void:
	var w: SimWorld = WorldTestKit.world()
	var _c: int = WorldTestKit.spawn(w, &"core", 0, 0, WorldTestKit.at(0.0, 0.0))
	var ships: PackedInt32Array = PackedInt32Array()
	for k: int in SHIPS:
		var _a: bool = ships.push_back(WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(400.0 + 30.0 * k, 100.0 * k), Vector3(0.0, 60.0, 0.0)))
	for _i: int in 3:
		w.step()
	var rig: NetViewRig = NetViewRig.new(w, WorldTestKit.content(), FaultModel.preset(FaultModel.Preset.TARGET, 67))
	var cs: ClientSession = rig.add_client(0, 0)
	rig.pump(32)
	var received: Dictionary[int, int] = {}
	var _s: int = cs._transport.packet.connect(func(_conn: int, _ch: int, b: PackedByteArray) -> void:
		if b[0] == Protocol.PROJECTILE_BATCH:
			_keys_of(b, received))
	var shots: ShotBuffer = ShotBuffer.new()
	var sent: int = 0
	var hit_keys: PackedInt64Array = PackedInt64Array()
	for t: int in SHOOT_TICKS + DRAIN_TICKS:
		w.step()
		var tick: int = w.tick()
		rig.send_tick(tick)
		shots.clear(tick)
		if t >= 20 and t < SHOOT_TICKS:
			for id: int in ships:
				shots.add_q(id, 0, tick & 0xFF, 0, 0)
				sent += 1
		var one: Array[EventAudience] = [rig.auds[0]]
		rig.router.route_shots(tick, shots, one)
		for b: PackedByteArray in rig.auds[0].shot_out:
			rig.server.send(rig.conns[0], Protocol.CH_SNAPSHOT, b, false)
		rig.auds[0].clear_out()
		if t >= 30 and t < SHOOT_TICKS and t % 10 == 0:                   # a HIT on ship 1's shot of 5 ticks ago
			var fired: int = tick - 5
			var hit: Array[SimEvent] = [EventRig.ev(SimEvent.Kind.HIT, ships[1], ships[0], 8.0, 0, PackedByteArray([1, fired & 0xFF]))]
			rig.send_events(hit)
			var _h: bool = hit_keys.push_back(_key(EntityId.slot(ships[0]), fired & 0xFF, fired))
		rig.pump()
		_read(cs.view())
		if t >= 30 and t < SHOOT_TICKS:
			for key: int in hit_keys:
				var fired_at: int = key >> 24
				if cs.view().render_tick >= float(fired_at + 5 + 4) and _drawn.get(key, 0) == _reads:
					fail("a HIT shot is still drawn at render tick %.1f, fired %d" % [cs.view().render_tick, fired_at])
					return
	var missing: int = 0
	for key: int in received:
		missing += 0 if _drawn.has(key) else 1
	print("NET67 target sent=%d received=%d drawn=%d missing=%d again=%d" % [sent, received.size(), _drawn.size(), missing, _again])
	assert_int(received.size()).is_greater_equal(floori(0.99 * float(sent)))       # two sends at 3 % loss
	assert_int(missing).is_equal(0)
	assert_int(_drawn.size()).is_equal(received.size())
	assert_int(_again).is_equal(0)
	assert_int(cs.view().shots.tracker.count()).is_equal(0)                       # all gone by range or HIT
	assert_int(cs.malformed).is_equal(0)


func test_dual_listener_clients_show_every_received_shot_once() -> void:
	var rig: DualListenerRig = DualListenerRig.new()
	assert_bool(rig.open()).is_true()
	var joined: bool = rig.join()
	assert_bool(joined).is_true()
	if not joined:
		rig.close()
		return
	var received: Array[Dictionary] = []
	var drawn: Array[Dictionary] = []
	for k: int in rig.clients.size():
		var got: Dictionary[int, int] = {}
		var seen: Dictionary[int, int] = {}
		received.append(got)
		drawn.append(seen)
		var _s: int = rig.links[k].packet.connect(func(_conn: int, _ch: int, b: PackedByteArray) -> void:
			if b[0] == Protocol.PROJECTILE_BATCH:
				_keys_of(b, got))
	var again: int = 0
	var newest_at_stop: int = 0
	var fired: Dictionary[int, int] = {}                  ## the server's projectile id -> shot key
	var grounded: Dictionary[int, int] = {}               ## keys the server's sim stopped on the ground
	for t: int in DUAL_TICKS + DRAIN_TICKS:
		rig.step()
		_grounded_of(rig.world.world, fired, grounded)
		if t == DUAL_TICKS:
			newest_at_stop = rig.clients[0].decoder.store.newest_tick
		for k: int in rig.clients.size():
			_drawn = drawn[k]
			_reads = t
			var before: int = _again
			_read(rig.clients[k].view())
			again += _again - before
	var expected: int = 0
	var shown: int = 0
	var hit_ground: int = 0                               ## not drawn: over before the client's render tick came to them
	for k: int in rig.clients.size():
		for key: int in received[k]:
			if int(received[k][key]) > newest_at_stop or int(received[k][key]) <= newest_at_stop - DUAL_TICKS + 30:
				continue
			expected += 1
			if drawn[k].has(key):
				shown += 1
			elif grounded.has(key):
				hit_ground += 1
	rig.close()
	var other: int = expected - shown - hit_ground
	print("NET67 dual_listener shots=%d drawn=%d hit_ground_first=%d other=%d again=%d" % [expected, shown, hit_ground, other, again])
	assert_int(shown).is_greater(0)
	# Grazing shots may differ (the client launches from a quantised pose): 2 or 3 of 3,600 when measured.
	assert_int(other).is_less_equal(floori(0.005 * float(expected)))
	assert_int(again).is_equal(0)
