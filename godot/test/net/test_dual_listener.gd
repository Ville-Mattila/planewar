extends GdUnitTestSuite
## NET-24: the dual_listener rig over real loopback sockets without netem (PR-time, so the nightly runner cannot rot),
## the pass rule with a failing case for every check, and the preset names.
## timing: runaway guards only (R0 B.17 A-97)

const WINDOW: int = 60


func _good_report() -> DualListenerRig.Report:
	var r: DualListenerRig.Report = DualListenerRig.Report.new()
	r.playing = DualListenerRig.CLIENTS
	for k: int in DualListenerRig.CLIENTS:
		var _a: bool = r.link_bps.push_back(20000.0)
		var _b: bool = r.kinds.push_back("enet" if k < DualListenerRig.ENET_CLIENTS else "ws")
	r.max_unreliable = Protocol.MAX_UNRELIABLE_BYTES
	r.snapshot_ratio_min = 0.97
	r.enet_rtt_min_ms = 100
	r.ticks = 1800
	r.wall_s = 60.0
	return r


func test_4_enet_and_4_ws_clients_play_the_400_entity_scene_inside_the_byte_cap() -> void:
	var rig: DualListenerRig = DualListenerRig.new()
	assert_bool(rig.open()).is_true()
	var joined: bool = rig.join()
	assert_bool(joined).override_failure_message("%d of 8 PLAYING" % rig.playing_count()).is_true()
	if not joined:
		rig.close()
		return
	var r: DualListenerRig.Report = rig.measure(WINDOW)
	rig.close()
	assert_int(Array(r.kinds).count("enet")).is_equal(DualListenerRig.ENET_CLIENTS)
	assert_int(Array(r.kinds).count("ws")).is_equal(DualListenerRig.WS_CLIENTS)
	assert_int(r.entities).is_greater_equal(CanonicalScene.DUAL_SHIPS)
	assert_array(Array(DualListenerRig.failures(r))).is_empty()
	assert_float(r.snapshot_ratio_min).is_greater_equal(0.9)                   # no netem: nothing is lost or reordered
	assert_float(r.enet_header_bps).is_greater(0.0)
	assert_float(r.enet_datagrams_ps).is_greater_equal(float(DualListenerRig.HZ) - 1.0)
	assert_int(r.second_bps.size()).is_equal(2 * DualListenerRig.CLIENTS)
	for i: int in DualListenerRig.CLIENTS:
		assert_float(r.link_bps[i]).is_greater(r.payload_bps[i])
	print("DUAL_LISTENER_SMOKE link_Bps=%s enet_header_Bps=%.0f saving_est=%.0f tick_p95_us=%d"
			% [str(r.link_bps), r.enet_header_bps, r.enet_flush_saving_bps, r.tick_p95_us])


func test_a_good_report_passes() -> void:
	assert_array(Array(DualListenerRig.failures(_good_report(), 50.0))).is_empty()


func test_each_rule_fails_on_its_own_violation() -> void:
	var r: DualListenerRig.Report = _good_report()
	r.playing = 7
	_assert_one(r, "7 of 8 clients PLAYING")
	r = _good_report()
	r.link_bps.remove_at(7)
	_assert_one(r, "7 of 8 clients measured")
	r = _good_report()
	r.link_bps[5] = 30001.0
	_assert_one(r, "client 5 (ws) 30001 B/s")
	r = _good_report()
	r.max_unreliable = 1201
	_assert_one(r, "unreliable packet of 1201 B")
	r = _good_report()
	r.malformed = 1
	_assert_one(r, "1 MALFORMED")
	r = _good_report()
	r.snapshot_ratio_min = 0.89
	_assert_one(r, "decoded snapshots on 0.890 of ticks < 0.90; the server ran 30.0 of 30 ticks/s (the runner kept up")
	r.wall_s = 73.5
	_assert_one(r, "the server ran 24.5 of 30 ticks/s (slow runner")
	r = _good_report()
	r.enet_rtt_min_ms = 2
	_assert_one(r, "not applied", 50.0)


func _assert_one(r: DualListenerRig.Report, needle: String, latency_ms: float = 0.0) -> void:
	var out: PackedStringArray = DualListenerRig.failures(r, latency_ms)
	assert_int(out.size()).is_equal(1)
	assert_str(out[0]).contains(needle)


func test_a_decode_ratio_at_target_passes() -> void:
	var r: DualListenerRig.Report = _good_report()
	r.snapshot_ratio_min = DualListenerRig.SNAPSHOT_RATIO_TARGET
	assert_array(Array(DualListenerRig.failures(r))).is_empty()


## The ratio counts ticks, not packets: a split tick once, a skipped (lost or overtaken) tick never.
func test_ticks_decoded_counts_distinct_ticks() -> void:
	var s: BaselineStore = BaselineStore.new(0)
	for t: int in [5, 6, 9]:
		var _f: BaselineFrame = s.begin(t, 0)
		s.newest_tick = t
	assert_int(DualListenerRig.ticks_decoded(s, 0)).is_equal(3)
	assert_int(DualListenerRig.ticks_decoded(s, 5)).is_equal(2)
	assert_int(DualListenerRig.ticks_decoded(s, 9)).is_equal(0)


func test_the_history_row_carries_the_ratio_per_transport_and_the_target() -> void:
	var r: DualListenerRig.Report = _good_report()
	r.snapshot_ratios = PackedFloat64Array([0.97, 0.5, 0.9, 0.95, 1.0, 0.99, 1.0, 1.0])
	var row: Dictionary = DualListenerRig.ratio_row(r)
	assert_str(str(row["row"])).is_equal("snapshot_decode_ratio")
	assert_float(float(row["enet_min"])).is_equal(0.5)
	assert_float(float(row["ws_min"])).is_equal(0.99)
	assert_float(float(row["target"])).is_equal(DualListenerRig.SNAPSHOT_RATIO_TARGET)


func test_preset_names_cover_the_fault_model_presets() -> void:
	assert_int(NetPresets.NAMES.size()).is_equal(FaultModel.Preset.size())
	for n: String in FaultModel.Preset.keys():
		assert_int(NetPresets.index_of(n)).is_equal(int(FaultModel.Preset[n]))
	assert_int(NetPresets.index_of("WIFI")).is_equal(-1)
	assert_object(NetPresets.model("WIFI")).is_null()
	assert_float(NetPresets.model("TARGET").latency_ms).is_equal(50.0)
