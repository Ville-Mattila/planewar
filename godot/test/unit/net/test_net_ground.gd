extends GdUnitTestSuite
## NET-67: NetGround (the segment test that skips samples) gives the results of the exact test, every tick's end-of-tick
## position against Terrain.height_at, on random shots over the hills of real maps.

const SHOTS: int = 600                      ## per map
const DT: float = 1.0 / 30.0
const PR: float = 0.5


## The exact rule: the first tick whose position is under the ground, else `born + life`.
static func _exact(terrain: Terrain, o: Vector3, v: Vector3, born: int, life: int) -> int:
	for t: int in range(born + 1, born + life + 1):
		var p: Vector3 = o + v * (float(t - born) * DT)
		if p.length() - Sphere.PLANET_RADIUS < terrain.height_at(p) + PR:
			return t
	return born + life


static func _tracker(count: int) -> ShotTracker:
	var t: ShotTracker = ShotTracker.new()
	var tick: int = 100
	while t.count() < count:
		var s: ShotBuffer = ShotBuffer.new()
		s.clear(tick)
		var refs: PackedInt32Array = PackedInt32Array()
		for k: int in mini(100, count - t.count()):
			s.add_q(EntityId.make(1, 1), 0, k, 0, 0)
			var _a: bool = refs.push_back(1)
		var _n: int = t.accept(ProjectileBatch.encode(tick, s, refs, 0, s.count), tick)
		tick += 1
	return t


## A shot from 2..120 m over the ground, any heading, pitched -14..+9 degrees; every fourth a slow long-lived one.
static func _aim(terrain: Terrain, rng: RandomNumberGenerator, t: ShotTracker, i: int) -> int:
	var up: Vector3 = Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
	var at: Vector3 = up * (Sphere.PLANET_RADIUS + terrain.height_at(up) + rng.randf_range(2.0, 120.0))
	var frame: Basis = Sphere.tangent_frame(up)
	var yaw: float = rng.randf_range(-PI, PI)
	var pitch: float = rng.randf_range(-0.25, 0.15)
	var dir: Vector3 = (frame.x * cos(yaw) + frame.y * sin(yaw)) * cos(pitch) + up * sin(pitch)
	var slow: bool = i % 4 == 0
	var life: int = 150 if slow else 35
	t.end_at(i, t.spawn_tick[i] + life)
	t.launch(i, at, dir * (300.0 if slow else 700.0), 0)
	return life


func test_the_segment_test_stops_the_shots_the_exact_test_stops_on_anvil_and_cradle() -> void:
	for map: String in ["anvil", "cradle"]:
		var terrain: Terrain = Terrain.new()
		assert_int(terrain.load_map("res://content/maps/" + map)).is_equal(OK)
		var rng: RandomNumberGenerator = RandomNumberGenerator.new()
		rng.seed = 67
		var t: ShotTracker = _tracker(SHOTS)
		var ground: NetGround = NetGround.new()
		var stopped: int = 0
		var differ: int = 0
		var far: int = 0
		var exact_samples: int = 0
		for i: int in t.count():
			var life: int = _aim(terrain, rng, t, i)
			var born: int = t.spawn_tick[i]
			var want: int = _exact(terrain, t.origin[i], t.velocity[i], born, life)
			exact_samples += want - born
			var to: int = born
			while to < mini(born + life, t.end_tick[i]):               # the render tick, 1 to 3 ticks per frame
				to = mini(to + rng.randi_range(1, 3), born + life)
				ground.advance(terrain, t, i, mini(to, t.end_tick[i]), PR, DT)
			var got: int = t.end_tick[i]
			stopped += 1 if want < born + life else 0
			differ += 1 if (want < born + life) != (got < born + life) else 0
			far += 1 if absi(got - want) > 1 else 0
		print("NET67 ground %s shots=%d stopped=%d differ=%d off_by_2=%d samples=%d exact=%d" % [
				map, SHOTS, stopped, differ, far, ground.samples, exact_samples])
		assert_int(stopped).is_greater(150)
		assert_int(SHOTS - stopped).is_greater(150)
		assert_int(differ).is_equal(0)
		assert_int(far).is_equal(0)
		assert_int(ground.samples).is_less(floori(exact_samples * 0.7))
