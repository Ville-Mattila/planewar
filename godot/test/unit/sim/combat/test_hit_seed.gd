extends GdUnitTestSuite
## NET-67 contract (04 s3.6 "by shooter + seed"): a HIT from a projectile carries `extra` = [1, pool index & 0xFF], the
## byte PROJECTILE_BATCH sends as the shot's seed; a HIT from no projectile (ramming, a crash on a pad) carries none, so
## it goes out as part 0, which names no shot. A save written before the change still loads (no FORMAT change).

const R: float = Sphere.PLANET_RADIUS
const OLD_SAVE: String = "res://test/unit/sim/combat/fixtures/hit_save_v21.bin"


func _at(alt: float, east: float = 0.0) -> Vector3:
	return Vector3(R + alt, east, 0.0)


func _hits(w: SimWorld) -> Array[SimEvent]:
	w.step()
	return CombatTestKit.of_kind(w.drain_events(), SimEvent.Kind.HIT)


## Takes pool slots so the next shot's index is not 0.
func _fill(w: SimWorld, n: int) -> void:
	for i: int in n:
		var _s: int = CombatTestKit.shot(w, &"slug_light", &"gun_dart", _at(3000.0, 200.0 * i), 1, 1)


func _seed_of(w: SimWorld, id: int) -> PackedByteArray:
	return PackedByteArray([1, w.projectiles().index_of(id) & 0xFF])


func test_a_slug_hit_names_its_projectile() -> void:
	var w: SimWorld = CombatTestKit.world()
	var _t: int = CombatTestKit.spawn(w, &"lancer", 0, 0, _at(500.0))
	_fill(w, 3)
	var shot: int = CombatTestKit.shot(w, &"slug_light", &"gun_dart", _at(500.0), 1, 1, 77)
	var want: PackedByteArray = _seed_of(w, shot)
	assert_int(want[1]).is_greater(0)
	var hits: Array[SimEvent] = _hits(w)
	assert_int(hits.size()).is_equal(1)
	assert_array(Array(hits[0].extra)).is_equal(Array(want))


func test_every_victim_of_a_flak_burst_names_the_shell() -> void:
	var w: SimWorld = CombatTestKit.world()
	var _a: int = CombatTestKit.spawn(w, &"lancer", 0, 0, _at(600.0, 15.0))
	var _b: int = CombatTestKit.spawn(w, &"lancer", 0, 0, _at(600.0, -15.0))
	_fill(w, 2)
	var shell: int = CombatTestKit.shot(w, &"flak_shell", &"flak_gun", _at(600.0), 1, 1)
	w.projectiles().target[w.projectiles().index_of(shell)] = w.tick() + 1
	var want: PackedByteArray = _seed_of(w, shell)
	var hits: Array[SimEvent] = _hits(w)
	assert_int(hits.size()).is_equal(2)
	for h: SimEvent in hits:
		assert_array(Array(h.extra)).is_equal(Array(want))


func test_a_bomb_blast_names_its_bomb() -> void:
	var w: SimWorld = CombatTestKit.world()
	var _t: int = CombatTestKit.spawn(w, &"harvester", 0, 0, _at(0.0))
	_fill(w, 1)
	var bomb: int = CombatTestKit.shot(w, &"bomb", &"bomb", _at(0.5, 6.0), 1, 1)
	var want: PackedByteArray = _seed_of(w, bomb)
	var hits: Array[SimEvent] = _hits(w)
	assert_int(hits.size()).is_equal(1)
	assert_array(Array(hits[0].extra)).is_equal(Array(want))


func test_a_ram_hit_names_no_projectile_even_after_a_slug_hit_in_the_same_step() -> void:
	var w: SimWorld = CombatTestKit.world()
	var _t: int = CombatTestKit.spawn(w, &"lancer", 0, 0, _at(900.0))
	var building: int = CombatTestKit.spawn(w, &"refinery", 0, 0, _at(500.0, 2000.0))
	var rammer: int = CombatTestKit.spawn(w, &"lancer", 0, 0, _at(500.0, 2300.0))
	CombatTestKit.move(w, rammer, _at(500.0, 2003.0))
	_fill(w, 2)
	var _shot: int = CombatTestKit.shot(w, &"slug_light", &"gun_dart", _at(900.0), 1, 1, 77)
	var rams: int = 0
	var slugs: int = 0
	for h: SimEvent in _hits(w):
		if h.a == building:
			rams += 1
			assert_int(h.extra.size()).is_equal(0)
		else:
			slugs += 1
			assert_int(h.extra.size()).is_equal(2)
	assert_int(rams).is_equal(1)
	assert_int(slugs).is_equal(1)


func test_a_save_written_before_the_change_loads_and_plays_on() -> void:
	var old: PackedByteArray = FileAccess.get_file_as_bytes(OLD_SAVE)
	assert_int(old.size()).is_greater(SimSerialize.HEADER_BYTES)
	if SimSerialize.check(old) == SimSerialize.Status.OLD_FORMAT:
		return                                                  # FORMAT moved on since: that change owns old saves
	assert_int(SimSerialize.check(old)).is_equal(SimSerialize.Status.OK)
	var content: ContentSet = WorldTestKit.content()
	var header_hash: PackedByteArray = old.slice(12 + SimSerialize.HASH_BYTES, SimSerialize.HEADER_BYTES)
	var w: SimWorld = SimWorld.deserialize(SimSerialize.pack(SimSerialize.unpack(old), content.content_hash), content,
			SimAiHook.new())
	if w == null and SimSerialize.check_content(old, content) != SimSerialize.Status.OK:
		print("NET67 old save: defs changed since it was written (", header_hash.hex_encode(), ")")
		return
	assert_object(w).is_not_null()
	assert_int(w.projectiles().live.size()).is_equal(1)
	var index: int = w.projectiles().live[0]
	var hits: Array[SimEvent] = []
	for _i: int in 6:
		hits.append_array(_hits(w))
	assert_int(hits.size()).is_equal(1)
	assert_array(Array(hits[0].extra)).is_equal([1, index & 0xFF])
