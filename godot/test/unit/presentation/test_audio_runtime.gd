extends GdUnitTestSuite
## ART-25: bus layout (07 s8.2), code ducking, sfx def loader, voice cap and priority stealing, event routing.

const NEAR: Vector3 = Vector3(10.0, 0.0, 0.0)
const FAR: Vector3 = Vector3(900.0, 0.0, 0.0)


func _catalog() -> SfxCatalog:
	var rows: Array = [
		{"id": "lo", "files": [], "bus": "SFX_World", "priority": 2, "max_instances": 99, "cooldown_ms": 0},
		{"id": "mid", "files": [], "bus": "SFX_World", "priority": 5, "max_instances": 99},
		{"id": "alert", "files": [], "bus": "Alerts", "priority": 9, "max_instances": 99},
		{"id": "cool", "files": [], "bus": "SFX_World", "priority": 5, "cooldown_ms": 500, "max_instances": 99},
		{"id": "two", "files": [], "bus": "SFX_World", "priority": 5, "max_instances": 2},
		{"id": "own", "files": [], "bus": "SFX_Own", "priority": 6, "max_instances": 99},
		{"id": "hum", "files": [], "bus": "Ambience", "priority": 3, "loop": true, "max_instances": 4},
		{"id": "bad_prio", "files": [], "priority": 12},
		{"files": []},
	]
	return SfxCatalog.from_variant({"sfx": rows})


func _emitter(cap: int) -> AudioEmitter:
	var e: AudioEmitter = auto_free(AudioEmitter.new())
	add_child(e)
	e.setup(_catalog(), cap)
	return e


func _ev(kind: int, extra0: int = -1) -> SimEvent:
	var ev: SimEvent = SimEvent.new()
	ev.kind = kind as SimEvent.Kind
	if extra0 >= 0:
		ev.extra = PackedByteArray([extra0])
	return ev


## An ALERT as the sim emits it: AlertKind in `a`, subject in `b`, and a decoy reason byte in `extra[0]`.
func _alert(kind: int) -> SimEvent:
	var ev: SimEvent = _ev(SimEvent.Kind.ALERT, AlertKind.Kind.UNIT_LOST)
	ev.a = kind
	ev.b = 77
	return ev


func test_bus_layout_matches_spec_and_saved_file() -> void:
	var saved: AudioBusLayout = load("res://default_bus_layout.tres") as AudioBusLayout
	assert_object(saved).is_not_null()
	var names: Array[String] = ["Music", "SFX_World", "SFX_Own", "SFX_UI", "Alerts", "Ambience", "Voice"]
	var db: Array[float] = [-8.0, -4.0, -3.0, -6.0, -2.0, -14.0, -4.0]
	for i: int in names.size():
		var p: String = "bus/%d/" % (i + 1)
		assert_str(str(saved.get(p + "name"))).is_equal(names[i])
		assert_float(float(saved.get(p + "volume_db"))).is_equal(db[i])
		assert_str(str(saved.get(p + "send"))).is_equal("Master")
	assert_bool(saved.get("bus/8/name") == null).is_true()
	var built: AudioBusLayout = AudioBuses.build_layout()
	for i: int in names.size():
		assert_str(str(built.get("bus/%d/name" % (i + 1)))).is_equal(names[i])


func test_ducking_alerts_and_own_fire() -> void:
	var d: BusDucker = BusDucker.new()
	d.on_play(AudioBuses.ALERTS)
	d.update(0.2)
	assert_float(d.offset_db(AudioBuses.MUSIC)).is_equal(-6.0)
	assert_float(d.offset_db(AudioBuses.SFX_WORLD)).is_equal(-3.0)
	assert_float(d.volume_db(AudioBuses.MUSIC)).is_equal(-14.0)
	d.update(0.99)
	d.update(0.05)
	d.update(0.05)
	assert_float(d.offset_db(AudioBuses.MUSIC)).is_greater(-6.0)
	d.update(2.0)
	assert_float(d.offset_db(AudioBuses.MUSIC)).is_equal(0.0)
	d.on_play(AudioBuses.SFX_OWN)
	d.update(0.1)
	assert_float(d.offset_db(AudioBuses.SFX_WORLD)).is_equal(-3.0)
	assert_float(d.offset_db(AudioBuses.MUSIC)).is_equal(0.0)


func test_ducker_applies_to_audio_server() -> void:
	AudioServer.set_bus_layout(AudioBuses.build_layout())
	var d: BusDucker = BusDucker.new()
	d.set_base_db(AudioBuses.MUSIC, -10.0)
	d.on_play(AudioBuses.ALERTS)
	d.update(0.5)
	d.apply()
	assert_float(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(AudioBuses.MUSIC))).is_equal_approx(-16.0, 0.01)


func test_sfx_loader_drops_malformed_rows() -> void:
	var c: SfxCatalog = _catalog()
	assert_int(c.size()).is_equal(7)
	assert_bool(c.has(&"bad_prio")).is_false()
	assert_int(c.get_def(&"hum").priority).is_equal(3)
	assert_bool(c.get_def(&"hum").loop).is_true()
	assert_int(SfxCatalog.load_file("res://content/defs/does_not_exist.json").size()).is_equal(0)


func test_voice_cap_values() -> void:
	assert_int(AudioEmitter.VOICES_LITE).is_equal(32)
	assert_int(AudioEmitter.VOICES_PC).is_equal(48)
	assert_int(_emitter(-1).voice_cap()).is_equal(AudioEmitter.default_voice_cap())


func test_32_voice_cap_enforced() -> void:
	var e: AudioEmitter = _emitter(32)
	for i: int in 100:
		var _v: int = e.request(&"mid", NEAR)
	assert_int(e.active_count()).is_equal(32)
	assert_int(e.voice_cap()).is_equal(32)


func test_steals_lowest_priority_then_farthest() -> void:
	var e: AudioEmitter = _emitter(4)
	var lo_near: int = e.request(&"lo", NEAR)
	var lo_far: int = e.request(&"lo", FAR)
	var _m1: int = e.request(&"mid", NEAR)
	var _m2: int = e.request(&"mid", FAR)
	var got: int = e.request(&"mid", NEAR)
	assert_int(got).is_equal(lo_far)
	assert_int(e.stolen_total).is_equal(1)
	var got2: int = e.request(&"mid", NEAR)
	assert_int(got2).is_equal(lo_near)


func test_low_priority_request_cannot_steal() -> void:
	var e: AudioEmitter = _emitter(2)
	var _a: int = e.request(&"mid", NEAR)
	var _b: int = e.request(&"mid", NEAR)
	assert_int(e.request(&"lo", NEAR)).is_equal(-1)
	assert_int(e.stolen_total).is_equal(0)


func test_priority_9_never_stolen() -> void:
	var e: AudioEmitter = _emitter(2)
	var a: int = e.request(&"alert", NEAR)
	var b: int = e.request(&"alert", FAR)
	assert_int(e.request(&"alert", NEAR)).is_equal(-1)
	assert_bool(a >= 0 and b >= 0).is_true()
	assert_int(e.stolen_total).is_equal(0)


func test_priority_override_beats_def_priority() -> void:
	var e: AudioEmitter = _emitter(1)
	var _a: int = e.request(&"mid", NEAR)
	assert_int(e.request(&"lo", NEAR, 8)).is_equal(0)
	assert_int(e.active_of(&"lo")).is_equal(1)


func test_cooldown_and_max_instances() -> void:
	var e: AudioEmitter = _emitter(8)
	assert_int(e.request(&"cool", NEAR)).is_not_equal(-1)
	assert_int(e.request(&"cool", NEAR)).is_equal(-1)
	e.update(0.6)
	assert_int(e.request(&"cool", NEAR)).is_not_equal(-1)
	var _t1: int = e.request(&"two", NEAR)
	var _t2: int = e.request(&"two", NEAR)
	assert_int(e.request(&"two", NEAR)).is_equal(-1)


func test_one_shots_expire_loops_release() -> void:
	var e: AudioEmitter = _emitter(4)
	var _s: int = e.request(&"mid", NEAR)
	var h: int = e.request(&"hum", NEAR)
	e.update(AudioEmitter.FALLBACK_S + 0.1)
	assert_int(e.active_count()).is_equal(1)
	e.release(h)
	assert_int(e.active_count()).is_equal(0)


func test_unknown_id_rejected() -> void:
	assert_int(_emitter(2).request(&"nope", NEAR)).is_equal(-1)


func test_pick_victim_pure() -> void:
	var prio: PackedInt32Array = [5, 2, 2, 9]
	var pos: PackedVector3Array = [NEAR, NEAR, FAR, FAR]
	var active: PackedInt32Array = [1, 1, 1, 1]
	assert_int(AudioEmitter.pick_victim(prio, pos, active, Vector3.ZERO)).is_equal(2)
	active[2] = 0
	assert_int(AudioEmitter.pick_victim(prio, pos, active, Vector3.ZERO)).is_equal(1)


func test_touchdown_selection_by_landing_grade() -> void:
	for g: int in [0, 1, 2]:
		assert_str(str(SfxRouter.touchdown_id(g))).is_equal("touchdown_hard")
	for g: int in [3, 4, 5, 6]:
		assert_str(str(SfxRouter.touchdown_id(g))).is_equal("touchdown_soft")
	assert_str(str(SfxRouter.route(_ev(SimEvent.Kind.LANDING, 5)))).is_equal("touchdown_soft")
	assert_str(str(SfxRouter.route(_ev(SimEvent.Kind.LANDING, 1)))).is_equal("touchdown_hard")


func test_alert_map_covers_every_kind() -> void:
	assert_int(SfxRouter.ALERT_IDS.size()).is_equal(32)
	assert_str(str(SfxRouter.alert_id(AlertKind.Kind.CORE_UNDER_ATTACK))).is_equal("alert_core_attack")
	assert_str(str(SfxRouter.alert_id(AlertKind.Kind.DUSK_WARN))).is_equal("alert_dusk")
	assert_str(str(SfxRouter.alert_id(AlertKind.Kind.LINK_WEAK))).is_equal("uplink_fade_static")
	assert_str(str(SfxRouter.alert_id(32))).is_equal("")
	assert_str(str(SfxRouter.route(_alert(AlertKind.Kind.BASE_UNDER_ATTACK)))).is_equal("alert_base_attack")
	var bare: SimEvent = _ev(SimEvent.Kind.ALERT)
	bare.a = AlertKind.Kind.BUILD_DONE
	assert_str(str(SfxRouter.route(bare))).is_equal("alert_info")


func test_ordinals_pinned_to_sim_enums() -> void:
	assert_int(SfxRouter.ALERT_IDS.size()).is_equal(AlertKind.Kind.size())
	var hard: PackedInt32Array = [LandingGrade.Grade.CRASH, LandingGrade.Grade.BENT, LandingGrade.Grade.HARD]
	assert_array(SfxRouter.HARD_GRADES).is_equal(hard)
	for g: int in LandingGrade.Grade.values():
		var want: String = "touchdown_hard" if hard.has(g) else "touchdown_soft"
		assert_str(str(SfxRouter.touchdown_id(g))).is_equal(want)


func test_router_requests_through_emitter() -> void:
	var cat: SfxCatalog = SfxCatalog.from_variant({"sfx": [
		{"id": "touchdown_hard", "files": [], "priority": 6}, {"id": "alert_base_attack", "files": [], "bus": "Alerts", "priority": 9}]})
	var e: AudioEmitter = auto_free(AudioEmitter.new())
	add_child(e)
	e.setup(cat, 4)
	var r: SfxRouter = SfxRouter.new(e)
	var evs: Array[SimEvent] = [_ev(SimEvent.Kind.LANDING, 2), _alert(AlertKind.Kind.BASE_UNDER_ATTACK), _ev(SimEvent.Kind.SPAWN)]
	assert_int(r.drain(evs)).is_equal(2)
	assert_int(e.active_of(&"touchdown_hard")).is_equal(1)
	e.update(0.1)
	assert_float(e.ducker.offset_db(AudioBuses.MUSIC)).is_less(0.0)
