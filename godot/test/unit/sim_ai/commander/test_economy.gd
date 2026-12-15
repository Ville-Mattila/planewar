extends GdUnitTestSuite
## AI-25 contract (05 s7.5, s7.5.1; R0 B.33 A-163): `EconomyParams` from the shipped `economy` block; the planner's reactive
## rules (EC4: the day-side Solar Array rule, `resolve_at` with the Reactor's Core exclusion, `radius_gap_m`, `supplied`);
## `ExpansionJob.deferred_pair` and its gate read through `OpeningBook.when_of` (EC5: no other pending step carried over);
## `TowerPlacer` type rule and fan score (EC6); the S4 bytes of `EconomyManager` and `CommanderBrain` FORMAT 3 (EC7).

const HZ: int = 30

var _p: BuildPlanner
var _m: MapSites
var _core0: Vector3


func before_test() -> void:
	_p = Ai23Kit.planner()
	_m = Ai23Kit.sites()
	_core0 = _m.slot_dir(0)
	_p.clear_view()
	_p.add_own(_def(&"core"), _core0, true)
	_p.enemy_hint = _m.slot_dir(2)


func _def(id: StringName) -> int:
	return int(Ai16Kit.content().entity_index[id])


func _block() -> Dictionary:
	return (Ai16Kit.content().bot_blocks["economy"] as Dictionary).duplicate(true)


func _prm() -> EconomyParams:
	return EconomyParams.from_dict(_block(), Ai16Kit.content(), HZ)


func _gc(a: Vector3, b: Vector3) -> float:
	return a.angle_to(b) * Sphere.PLANET_RADIUS


func test_params_from_the_shipped_block() -> void:
	var p: EconomyParams = _prm()
	assert_object(p).is_not_null()
	assert_int(p.harvesters_max).is_equal(8)
	assert_float(p.power_low).is_equal_approx(1.1, 1e-6)
	assert_float(p.power_stop).is_equal_approx(1.6, 1e-6)
	assert_int(p.tower_low).is_equal(_def(&"autocannon_turret"))
	assert_int(p.storage_full_ticks).is_equal(30 * HZ)
	assert_float(p.roster_reserve_ore).is_equal_approx(300.0, 1e-6)
	for k: String in EconomyParams.KEYS:
		var b: Dictionary = _block()
		b.erase(k)
		assert_object(EconomyParams.from_dict(b, Ai16Kit.content(), HZ)).override_failure_message("without " + k).is_null()
	var bad: Dictionary = _block()
	bad["missile_seen"] = ["bomber", "no_such_def"]
	assert_object(EconomyParams.from_dict(bad, Ai16Kit.content(), HZ)).is_null()


func test_solar_sites_keep_to_the_day_side() -> void:
	_p.sun_dir = Vector3(0.0, 0.0, 1.0)
	_p.solar_min = 0.99
	var tok: SiteToken = SiteToken.parse("core")
	for k: int in 6:
		var s: Vector3 = _p.resolve_site(_def(&"solar_array"), tok, 0, k, 0)
		assert_int(_p.status).is_equal(BuildPlanner.Status.OK)
		assert_float(Economy.solar_factor(s, _p.sun_dir, false, 0.5, 1.0)).is_greater_equal(0.99)
	var t: Vector3 = _p.resolve_site(_def(&"autocannon_turret"), tok, 0, 0, 0)   # other structures: no sun rule
	assert_float(t.z).is_less(0.0)
	_p.sun_dir = Vector3(0.0, 0.0, -1.0)
	var n: Vector3 = _p.resolve_site(_def(&"solar_array"), tok, 0, 0, 0)
	assert_float(n.z).is_less(0.0)


func test_resolve_at_keeps_a_reactor_away_from_the_core() -> void:
	var a: Vector3 = Sphere.slerp_dir(_core0, _m.slot_dir(1), 100.0 / (_core0.angle_to(_m.slot_dir(1)) * Sphere.PLANET_RADIUS))
	var free: Vector3 = _p.resolve_at(_def(&"reactor"), a, 0, 0.0)
	assert_int(_p.status).is_equal(BuildPlanner.Status.OK)
	assert_float(_gc(free, _core0)).is_less(300.0)
	var far: Vector3 = _p.resolve_at(_def(&"reactor"), a, 0, 300.0)
	assert_int(_p.status).is_equal(BuildPlanner.Status.OK)
	assert_float(_gc(far, _core0)).is_greater_equal(300.0)
	assert_float(_gc(far, _core0)).is_less_equal(600.0)


func test_resolve_at_pulls_an_outside_anchor_to_the_radius_edge() -> void:
	var trap: Vector3 = _m.home_trap(0)
	assert_float(_p.radius_gap_m(trap)).is_greater(500.0)
	var py: Vector3 = _p.resolve_at(_def(&"relay_pylon"), trap, 0, 0.0)
	assert_int(_p.status).is_equal(BuildPlanner.Status.OK)
	assert_float(_gc(py, _core0)).is_less_equal(600.0)
	assert_float(_gc(py, _core0)).is_greater(400.0)
	assert_bool(_p.supplied(py)).is_true()
	assert_bool(_p.supplied(trap)).is_false()
	var ex: Vector3 = _p.resolve_at(_def(&"ice_extractor"), trap, 0, 0.0)   # on a node: never pulled, waits for a radius
	assert_object(ex).is_equal(Vector3.ZERO)
	assert_int(_p.status).is_equal(BuildPlanner.Status.BLOCKED)


func _book(steps: Array) -> OpeningBook:
	var errs: Array[String] = []
	var b: OpeningBook = OpeningBook.compile({"id": "t_book", "doctrine": "vanguard", "steps": steps}, Ai23Kit.content(), errs)
	assert_array(errs).is_empty()
	return b


func _ctx(t_s: float, ore: float) -> BookContext:
	var c: BookContext = BookContext.new()
	c.size_defs(DefRanges.END)
	c.t_s = t_s
	c.ore = ore
	return c


func test_the_deferred_pair_is_the_pending_expansion_pair() -> void:
	var b: OpeningBook = _book([
		{"do": "produce", "def": "dart", "n": 1},
		{"do": "produce", "def": "scout", "n": 1, "when": "t>=600"},
		{"do": "order", "kind": "move", "unit": "dart|scout", "to": "contested_field", "when": "t>=420|ore>=900"},
		{"do": "build", "def": "outpost", "near": "contested_field", "when": "presence"}])
	var run: BookRun = BookRun.new(b)
	run.finish(BookRun.DONE)
	run.done = true
	var outpost: int = _def(&"outpost")
	assert_int(ExpansionJob.deferred_pair(run, outpost)).is_equal(2)   # the pending produce is not carried over
	var job: ExpansionJob = ExpansionJob.new(_prm(), Ai23Kit.params(), outpost, HZ)
	job.capture(3, run)
	assert_int(job.pair_of(3)).is_equal(2)
	assert_int(job.wanted(3, run, _ctx(300.0, 400.0), false)).is_equal(0)   # the gate (when_of) waits on the clock
	assert_int(job.wanted(3, run, _ctx(300.0, 950.0), false)).is_equal(ExpansionJob.SRC_BOOK)
	assert_int(job.wanted(3, run, _ctx(430.0, 0.0), false)).is_equal(ExpansionJob.SRC_BOOK)
	job.start(3, ExpansionJob.SRC_BOOK, 9000)
	assert_int(job.phase_of(3)).is_equal(ExpansionJob.Phase.MOVE)
	job.reset()
	job.capture(3, run)
	job.start(3, ExpansionJob.SRC_BOOK, 9000)
	var host: BookHost = BookHost.new()                                         # FAIL everywhere: the job drops
	assert_int(job.step(3, 9001, run, host)).is_equal(EconomyManager.NONE)
	assert_int(job.phase_of(3)).is_equal(ExpansionJob.Phase.IDLE)
	assert_int(job.wanted(3, run, _ctx(430.0, 0.0), false)).is_equal(0)       # each trigger fires once
	assert_int(job.wanted(3, run, _ctx(430.0, 0.0), true)).is_equal(ExpansionJob.SRC_DEPLETED)


func test_no_deferred_pair_when_it_ran_or_the_book_has_none() -> void:
	var b: OpeningBook = _book([
		{"do": "order", "kind": "move", "unit": "dart|scout", "to": "contested_field", "when": "t>=100"},
		{"do": "build", "def": "outpost", "near": "contested_field", "when": "presence"},
		{"do": "produce", "def": "dart", "n": 1, "when": "t>=600"}])
	var run: BookRun = BookRun.new(b)
	run.finish(BookRun.DONE)                                                    # the move went out before the hand-over
	assert_int(ExpansionJob.deferred_pair(run, _def(&"outpost"))).is_equal(-1)
	var none: BookRun = BookRun.new(_book([{"do": "produce", "def": "dart", "n": 1}]))
	assert_int(ExpansionJob.deferred_pair(none, _def(&"outpost"))).is_equal(-1)


func test_tower_type_reads_the_attack_memory() -> void:
	var tp: TowerPlacer = TowerPlacer.new(_prm(), Ai16Kit.content(), _p)
	var have: PackedInt32Array = PackedInt32Array()
	var _r: int = have.resize(DefRanges.END)
	have.fill(0)
	assert_int(tp.tower_type(0, 100, have)).is_equal(_def(&"autocannon_turret"))   # nothing seen: the fewer, low first
	have[_def(&"autocannon_turret")] = 1
	assert_int(tp.tower_type(0, 100, have)).is_equal(_def(&"flak_battery"))
	var bytes: PackedByteArray = _placer_bytes(tp)
	assert_int(bytes.size()).is_equal(TowerPlacer.BYTES)


func test_tower_site_faces_the_enemy_and_stays_supplied() -> void:
	var tp: TowerPlacer = TowerPlacer.new(_prm(), Ai16Kit.content(), _p)
	var def: int = _def(&"autocannon_turret")
	var s: Vector3 = tp.site(0, def, _core0, _core0, 100)
	assert_object(s).is_not_equal(Vector3.ZERO)
	assert_bool(_p.accepts(def, s)).is_true()
	assert_bool(_p.supplied(s)).is_true()
	var to_foe: Vector3 = (_m.slot_dir(2) - _core0 * _core0.dot(_m.slot_dir(2))).normalized()
	var off: Vector3 = (s - _core0 * _core0.dot(s)).normalized()
	assert_float(off.dot(to_foe)).is_greater(0.5)
	var g: float = _gc(s, _core0)
	assert_float(g).is_between(140.0, 360.0)
	assert_int(tp.st_scored).is_greater(0)


func _placer_bytes(tp: TowerPlacer) -> PackedByteArray:
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	tp.write(b)
	return b.data_array


func test_economy_bytes_round_trip() -> void:
	var c: ContentSet = Ai16Kit.content()
	var e: EconomyManager = EconomyManager.new(_prm(), c, _m, _p, Ai23Kit.params(), HZ)
	var bytes: PackedByteArray = e.serialize()
	assert_int(bytes[0]).is_equal(EconomyManager.FORMAT)
	var e2: EconomyManager = EconomyManager.new(_prm(), c, _m, _p, Ai23Kit.params(), HZ)
	assert_bool(e2.deserialize(bytes)).is_true()
	assert_bool(e2.serialize() == bytes).is_true()
	assert_bool(e2.deserialize(bytes.slice(0, bytes.size() - 1))).is_false()
	var junk: PackedByteArray = bytes.duplicate()
	junk[0] = EconomyManager.FORMAT + 1
	assert_bool(e2.deserialize(junk)).is_false()
	assert_bool(e2.deserialize(PackedByteArray())).is_true()


func test_commander_format_3_carries_the_economy_section() -> void:
	var slots: PackedInt32Array = PackedInt32Array([0, 2])
	var w: SimWorld = Ai27Kit.world(25, slots, [&"vanguard", &"bulwark"])
	var d: AiDriver = Ai27Kit.driver(w, slots, 2)
	var _h: int = Ai27Kit.run(w, 3 * HZ)
	var cb: CommanderBrain = Ai27Kit.commander(d)
	assert_object(cb.economy).is_not_null()
	cb.economy.expansion.start(2, ExpansionJob.SRC_DEPLETED, 77)
	var bytes: PackedByteArray = cb.serialize()
	assert_int(CommanderBrain.FORMAT).is_equal(3)
	var w2: SimWorld = Ai27Kit.world(25, slots, [&"vanguard", &"bulwark"])
	var cb2: CommanderBrain = Ai27Kit.commander(Ai27Kit.driver(w2, slots, 2))
	assert_bool(cb2.deserialize(bytes)).is_true()
	assert_bool(cb2.serialize() == bytes).is_true()
	assert_int(cb2.economy.expansion.phase_of(2)).is_equal(ExpansionJob.Phase.MOVE)
	var old: PackedByteArray = bytes.duplicate()
	old[0] = 2                                                                # FORMAT 2 (no economy section)
	assert_bool(cb2.deserialize(old)).is_false()
	assert_int(cb2.economy.expansion.phase_of(2)).is_equal(ExpansionJob.Phase.IDLE)   # a refusal resets the manager


func test_power_full_skips_only_surplus_power_builds() -> void:
	var slots: PackedInt32Array = PackedInt32Array([0])
	var w: SimWorld = Ai27Kit.world(25, slots, [&"vanguard"])
	var d: AiDriver = Ai27Kit.driver(w, slots, 1)
	var _h: int = Ai27Kit.run(w, 2 * HZ)
	var cb: CommanderBrain = Ai27Kit.commander(d)
	var h: CommanderHost = cb.host
	h.power_low = 10.0
	assert_bool(h.power_full(_def(&"solar_array"))).is_false()                 # below power_low: never full
	h.power_low = 0.5
	h.power_stop = 100.0
	assert_bool(h.power_full(_def(&"solar_array"))).is_false()                 # within power_stop with it
	h.power_stop = 1.5
	assert_bool(h.power_full(_def(&"solar_array"))).is_true()                  # >= (20 + 12) / 20 = 1.6 > 1.5
	assert_bool(h.power_full(_def(&"autocannon_turret"))).is_false()           # not a power build
	assert_bool(h.power_full(_def(&"outpost"))).is_false()                     # an Outpost is expansion, not power
	h.power_stop = 0.0
	assert_bool(h.power_full(_def(&"solar_array"))).is_false()                 # no power rule
