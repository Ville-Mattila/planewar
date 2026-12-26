extends GdUnitTestSuite
## APP-02: the online source of MatchController over a headless loopback match: join, possess, fly, build and release
## through the controller; events back as SimEvents; world / save / load / pause refused; the end reasons reach the flow.

const KEY_HEX: String = "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff"

var _rig: AppOnlineRig
var _mc: OnlineMatchController


func before_test() -> void:
	AppSavesBox.open("online")
	_rig = AppOnlineRig.new()


func after_test() -> void:
	AppSavesBox.close()
	_rig = null


func _join(token: PackedByteArray = PackedByteArray([1, 2, 3])) -> OnlineMatchController:
	_mc = auto_free(_rig.join(token)) as OnlineMatchController
	return _mc


func _thrust() -> PilotInput:
	var p: PilotInput = PilotInput.new()
	p.thrust = 1.0
	return p


static func _own_structures(v: SimView) -> int:
	var n: int = 0
	for id: int in v.structures():
		n += 1 if v.team(id) == 0 else 0
	return n


func test_join_plays_on_the_net_view_and_refuses_offline_only_calls() -> void:
	_join()
	assert_bool(_mc.is_running()).is_false()
	assert_int(_mc.submit(Command.release(0)).code).is_equal(CommandResult.Code.REJECTED_PHASE)
	var ready: Array[int] = [0]
	var _a: int = _mc.online_ready.connect(func() -> void: ready[0] += 1)
	assert_bool(_rig.play()).is_true()
	assert_int(ready[0]).is_equal(1)
	assert_bool(_mc.view() is NetSimView).is_true()
	assert_bool(_mc.terrain().is_loaded()).is_true()
	assert_int(_mc.local_slot()).is_equal(0)
	assert_str(String(_mc.setup.map_id)).is_equal("tiny_test")
	assert_int(_mc.setup.slot_of(1).team).is_equal(1)
	assert_object(_mc.world()).is_null()
	assert_object(_mc.session()).is_null()
	assert_object(_mc.ai()).is_null()
	assert_array(_mc.save_bytes()).is_empty()
	assert_int(_mc.save_file("user://nope.sav")).is_equal(ERR_UNAVAILABLE)
	assert_bool(_mc.load_bytes(PackedByteArray(), _rig.content).ok).is_false()
	assert_bool(_mc.load_file("user://nope.sav", _rig.content).ok).is_false()
	assert_bool(_mc.start(AppOnlineRig.setup_tiny(), _rig.content).ok).is_false()
	_mc.set_paused(true)
	assert_bool(_mc.is_paused()).is_false()
	var tick: int = _mc.tick()
	_rig.step(10)
	assert_int(_mc.tick()).is_greater(tick)
	assert_bool(_mc.join(_rig.content, _rig.server.connect_client(), 0, PackedByteArray()).ok).is_false()


func test_possess_fly_build_and_release_through_the_controller() -> void:
	_join()
	assert_bool(_rig.play()).is_true()
	var id: int = _rig.spawn_dart()
	assert_int(id).is_not_equal(0)
	_mc.router.sampler = func() -> PilotInput: return _thrust()
	_mc.apply_settings({"tier": InputClass.TIER_RAW})
	var changes: Array[int] = []
	var _a: int = _mc.possession_changed.connect(func(e: int) -> void: changes.append(e))
	var rejected: Array[int] = []
	var _b: int = _mc.possess_rejected.connect(func(e: int, _r: CommandResult) -> void: rejected.append(e))
	assert_int(_mc.possess(id).code).is_equal(CommandResult.Code.ACCEPTED)
	var seen_possessed: bool = false
	for _i: int in 90:
		_rig.step()
		seen_possessed = seen_possessed or _mc.events().any(func(e: SimEvent) -> bool: return e.kind == SimEvent.Kind.POSSESSED and e.a == id)
	assert_bool(seen_possessed).is_true()
	assert_int(_mc.possessed_id).is_equal(id)
	assert_array(changes).contains([id])
	assert_array(rejected).is_empty()
	assert_int(_mc.router.current_mode()).is_equal(InputRouter.Mode.FLIGHT)
	assert_int(_rig.session.possessed_of(0)).is_equal(id)
	assert_bool(_mc.client.prediction.flying()).is_true()
	var pose: Transform3D = _mc.render_pose(1.0)
	var predicted: ShipState = _mc.client.prediction.render_state(1.0)
	assert_vector(pose.origin).is_equal_approx(predicted.p, Vector3.ONE * 0.01)
	assert_vector(-pose.basis.z).is_equal_approx(predicted.fwd, Vector3.ONE * 0.01)
	var from: Vector3 = _rig.world.view().pos(id)
	_rig.step(30)
	assert_float(_rig.world.view().pos(id).distance_to(from)).is_greater(20.0)
	var pad: int = _rig.content.entity_index[&"pad"]
	var cell: int = _rig.free_cell(pad)
	assert_int(cell).is_greater(-1)
	var count: int = _own_structures(_rig.world.view())
	assert_int(_mc.submit(Command.build(0, pad, cell, 0)).code).is_equal(CommandResult.Code.ACCEPTED)
	_rig.step(40)
	assert_int(_own_structures(_rig.world.view())).is_equal(count + 1)
	assert_int(_own_structures(_mc.view())).is_equal(count + 1)
	assert_int(_mc.release().code).is_equal(CommandResult.Code.ACCEPTED)
	_rig.step(20)
	assert_int(_mc.possessed_id).is_equal(0)
	assert_int(_rig.session.possessed_of(0)).is_equal(0)
	assert_int(_mc.router.current_mode()).is_equal(InputRouter.Mode.RTS)


func test_a_refused_possess_is_reported_once() -> void:
	_join()
	assert_bool(_rig.play()).is_true()
	var rejected: Array[int] = []
	var _a: int = _mc.possess_rejected.connect(func(e: int, _r: CommandResult) -> void: rejected.append(e))
	var core_def: int = _rig.content.entity_index[&"core"]
	var core: int = MatchQueries.own_structure(_mc.view(), 0, core_def)
	var _p: CommandResult = _mc.possess(core)
	_rig.step(90)
	assert_array(rejected).is_equal([core])
	assert_int(_mc.possessed_id).is_equal(0)


func test_a_refused_switch_is_reported_at_once_and_never_again() -> void:
	_join()
	assert_bool(_rig.play()).is_true()
	var id: int = _rig.spawn_dart()
	var rejected: Array[int] = []
	var _a: int = _mc.possess_rejected.connect(func(e: int, _r: CommandResult) -> void: rejected.append(e))
	var _p: CommandResult = _mc.possess(id)
	_rig.step(30)
	assert_int(_mc.possessed_id).is_equal(id)
	var core_def: int = _rig.content.entity_index[&"core"]
	var core: int = MatchQueries.own_structure(_mc.view(), 0, core_def)
	var _q: CommandResult = _mc.possess(core)
	for _i: int in 30:
		_rig.step()
		if not rejected.is_empty():
			break
	assert_int(_mc.client.prediction.state).is_equal(Prediction.State.PREDICTING)   # NET-68: still flying the held unit
	assert_int(_mc.possessed_id).is_equal(id)
	assert_array(rejected).is_equal([core])
	_rig.step(5)
	var _r: CommandResult = _mc.release()
	_rig.step(30)
	assert_array(rejected).is_equal([core])


func test_a_possess_before_playing_is_refused_once() -> void:
	_join()
	var rejected: Array[int] = []
	var _a: int = _mc.possess_rejected.connect(func(e: int, _r: CommandResult) -> void: rejected.append(e))
	assert_int(_mc.possess(5).code).is_equal(CommandResult.Code.REJECTED_PHASE)
	assert_bool(_rig.play()).is_true()
	_rig.step(90)
	assert_array(rejected).is_equal([5])


## Ticks against the frame deltas the engine hands out (each capped at the catch-up limit), so a slow host cannot fail it.
func test_the_client_ticks_at_tick_hz_over_real_frames() -> void:
	_join()
	add_child(_mc)
	assert_bool(_rig.play()).is_true()
	await get_tree().process_frame
	var from: int = _mc.client.ticks
	var cap: float = float(MatchController.MAX_CATCH_UP) / 30.0
	var elapsed: float = 0.0
	while elapsed < 2.0:
		await get_tree().process_frame
		elapsed += minf(get_process_delta_time(), cap)
	var rate: float = float(_mc.client.ticks - from) / elapsed
	assert_float(rate).is_between(24.0, 36.0)


## Degrees between the server ship's nose and the fixed aim `ticks` after a 30 deg MOUSE_AIM turn (default pointer
## steering, auto-level off so the aim stands), over the last 30 of them.
func _aim_errors(ticks: int) -> PackedFloat32Array:
	assert_bool(_rig.play()).is_true()
	var id: int = _rig.spawn_dart()
	_mc.router.sampler = func() -> PilotInput: return PilotInput.new()
	_mc.apply_settings({"steer": AssistProfile.Steer.MOUSE_AIM, "auto_level": false, "cruise": false})
	var _p: CommandResult = _mc.possess(id)
	_rig.step(45)
	var b: Basis = _rig.world.view().basis(id)
	var up: Vector3 = _rig.world.view().pos(id).normalized()
	var aim: Vector3 = (-b.z).rotated(up, deg_to_rad(30.0))
	_mc.router.assist_state.aim = aim
	var out: PackedFloat32Array = PackedFloat32Array()
	for k: int in ticks:
		_rig.step()
		if k >= ticks - 30:
			var _a: bool = out.push_back(rad_to_deg((-_rig.world.view().basis(id).z).angle_to(aim)))
	return out


func test_mouse_aim_settles_online_at_target() -> void:
	_rig.server.set_fault_model(NetPresets.model("TARGET"))
	_join()
	var errors: PackedFloat32Array = _aim_errors(120)
	var worst: float = 0.0
	for e: float in errors:
		worst = maxf(worst, e)
	assert_float(worst).override_failure_message("aim error still %.1f deg after 90 ticks" % worst).is_less(2.0)


func test_a_death_plays_the_death_cam_and_opens_the_chooser() -> void:
	var dev: DevMatchOnline = auto_free(DevMatchOnline.new()) as DevMatchOnline
	dev.auto_start = false
	add_child(dev)
	dev.opts = DevMatchOptions.parse(PackedStringArray())
	dev._content = _rig.content
	assert_bool(dev.join_match(_rig.server.connect_client(), 0, PackedByteArray([1, 2, 3])).ok).is_true()
	_rig.mc = dev.online
	for _i: int in 60:
		_rig.step()
		dev._process(1.0 / 30.0)
	var id: int = _rig.spawn_dart()
	var _p: CommandResult = dev.online.possess(id)
	for _i: int in 45:
		_rig.step()
		dev.rig.step(1.0 / 30.0)
	assert_int(dev.online.possessed_id).is_equal(id)
	var done: Array[int] = [0]
	var _a: int = dev.rig.death_cam_done.connect(func(_w: Vector3) -> void: done[0] += 1)
	var _k: CommandResult = _rig.world.apply_command(CommandPayload.debug_set(0, id, CommandPayload.SET_HP, 0.0))
	var seen: bool = false
	for _i: int in 300:
		_rig.step()
		dev.rig.step(1.0 / 30.0)
		seen = seen or dev.rig.in_death_cam()
	assert_bool(seen).is_true()
	assert_int(done[0]).is_equal(1)
	assert_bool(dev.ui_host.chooser_view.visible).is_true()


func test_the_session_is_still_ticked_after_a_loss_and_can_resume() -> void:
	_join()
	assert_bool(_rig.play()).is_true()
	var resumed: Array[int] = [0]
	var _a: int = _mc.match_resumed.connect(func() -> void: resumed[0] += 1)
	_rig.server.close(_rig.session.peers()[0].link.conn, Transport.DisconnectReason.LOCAL_CLOSE)
	_rig.step(5)
	assert_str(String(_mc.outcome)).is_equal(String(OnlineMatchController.LOST))
	var ticks: int = _mc.client.ticks
	_rig.step(10)
	assert_int(_mc.client.ticks).is_equal(ticks + 10)
	_mc.client.state = ClientSession.State.PLAYING   # NET-20's retry inside tick() ends here
	_rig.step()
	assert_int(resumed[0]).is_equal(1)
	assert_str(String(_mc.outcome)).is_empty()
	assert_int(_mc.router.current_mode()).is_equal(InputRouter.Mode.RTS)


func test_events_translate_from_the_wire_table() -> void:
	_join()
	assert_bool(_rig.play()).is_true()
	var id: int = _rig.spawn_dart()
	var view: NetSimView = _mc.client.view()
	var index: int = view.index_of(id)
	var w: WireEvent = WireEvent.new()
	w.kind = SimEvent.Kind.LANDING
	w.tick = 5
	w.v = PackedInt32Array([index, EventCodec.NONE_REF, 3, 200, 1, 0, 4])
	var e: SimEvent = NetEventAdapter.to_sim(w, view)
	assert_int(e.a).is_equal(id)
	assert_int(e.b).is_equal(0)
	assert_int(e.extra[0]).is_equal(3)
	assert_vector(e.pos).is_equal(view.pos(id))
	w.kind = SimEvent.Kind.ALERT
	w.v = PackedInt32Array([AlertKind.Kind.BASE_UNDER_ATTACK, index, 0, 2])
	w.pos = Vector3(0.0, 0.0, Sphere.PLANET_RADIUS)
	var alert: SimEvent = NetEventAdapter.to_sim(w, view)
	assert_int(alert.a).is_equal(AlertKind.Kind.BASE_UNDER_ATTACK)
	assert_int(alert.b).is_equal(id)
	assert_int(alert.team).is_equal(0)
	assert_vector(alert.pos).is_equal(w.pos)
	assert_float(alert.value).is_equal(2.0)


func test_a_death_seen_in_events_is_not_a_ghost() -> void:
	_join()
	assert_bool(_rig.play()).is_true()
	assert_bool(_mc.removed_is_death(1234)).is_false()
	var watcher: GhostWatcher = GhostWatcher.new(1)   # watched as the other team, the slot 0 Dart is foreign
	var id: int = _rig.spawn_dart()
	watcher.observe(_mc.view(), 1.0, func(_i: int) -> bool: return false)
	var r: CommandResult = _rig.world.apply_command(CommandPayload.debug_set(0, id, CommandPayload.SET_HP, 0.0))
	assert_int(r.code).is_equal(CommandResult.Code.ACCEPTED)
	_rig.step(20)
	assert_bool(_mc.removed_is_death(id)).is_true()
	watcher.observe(_mc.view(), 2.0, _mc.removed_is_death)
	assert_int(watcher.tracker.count()).is_equal(0)


func test_a_match_end_reaches_the_flow_with_its_reason() -> void:
	_join()
	assert_bool(_rig.play()).is_true()
	var ends: Array = []
	var _a: int = _mc.match_ended.connect(func(o: StringName, r: int) -> void: ends.append([o, r]))
	var drained: Array[int] = []
	var _b: int = _mc.ticked.connect(func(_t: int) -> void:
		for e: SimEvent in _mc.events():
			drained.append(e.kind))
	var msg: PackedByteArray = PackedByteArray()
	var _r: int = msg.resize(SessionCodec.MATCH_END_HEAD_BYTES)
	msg[0] = Protocol.MATCH_END
	msg[2] = Protocol.MatchEndReason.size() - 1
	_rig.server.send(_rig.session.peers()[0].link.conn, Protocol.CH_CONTROL, msg, true)
	_rig.step(3)
	assert_array(ends).is_equal([[OnlineMatchController.MATCH_END, Protocol.MatchEndReason.size() - 1]])
	assert_array(drained).contains([SimEvent.Kind.MATCH_END])
	assert_int(_mc.router.current_mode()).is_equal(InputRouter.Mode.MENU)
	assert_int(_mc.submit(Command.release(0)).code).is_equal(CommandResult.Code.REJECTED_PHASE)


func test_a_lost_connection_is_reported() -> void:
	_join()
	assert_bool(_rig.play()).is_true()
	var ends: Array[StringName] = []
	var _a: int = _mc.match_ended.connect(func(o: StringName, _r: int) -> void: ends.append(o))
	_rig.server.close(_rig.session.peers()[0].link.conn, Transport.DisconnectReason.LOCAL_CLOSE)
	_rig.step(5)
	assert_array(ends).is_equal([OnlineMatchController.LOST])
	assert_bool(_mc.is_running()).is_true()


func test_a_refusal_carries_the_server_reason() -> void:
	var other: PackedByteArray = PackedByteArray()
	var _r: int = other.resize(Protocol.HASH_BYTES)
	other[0] = 1
	_rig.session.content_hash = other
	_join()
	assert_bool(_rig.play(30)).is_false()
	assert_str(String(_mc.outcome)).is_equal(String(OnlineMatchController.REFUSED))
	assert_int(_mc.reason).is_equal(Protocol.RefuseReason.CONTENT_HASH)


func test_the_screen_flow_routes_by_outcome() -> void:
	var host: Control = auto_free(Control.new()) as Control
	add_child(host)
	var flow: ScreenFlow = auto_free(ScreenFlow.new()) as ScreenFlow
	add_child(flow)
	flow.setup(host)
	var args: Array[Dictionary] = []
	for id: StringName in [ScreenId.MATCH, ScreenId.RECONNECTING, ScreenId.RESULTS, ScreenId.MAIN_MENU]:
		flow.register(id, func() -> FlowScreen: return FlowScreen.new())
	var _a: int = flow.screen_changed.connect(func(_id: StringName, a: Dictionary) -> void: args.append(a))
	var cases: Array = [[OnlineMatchController.MATCH_END, ScreenId.RESULTS], [OnlineMatchController.LOST, ScreenId.RECONNECTING],
			[OnlineMatchController.REFUSED, ScreenId.MAIN_MENU], [OnlineMatchController.BAD_MAP, ScreenId.MAIN_MENU]]
	for c: Array in cases:
		var _s: bool = flow.start(ScreenId.MATCH)
		assert_bool(OnlineScreens.route(flow, c[0], 2, 0, 1)).is_true()
		assert_str(String(flow.current_id)).is_equal(String(c[1]))
		assert_int(args.back()["reason"]).is_equal(2)


func test_the_dev_token_passes_the_server_verifier_and_is_not_kept() -> void:
	var keys: JoinKeys = JoinKeys.parse(KEY_HEX, "")
	_rig.session.tokens = JoinTokenVerifier.new(keys, DevMatchToken.match_id(), _rig.content.content_hash)
	var token: PackedByteArray = DevMatchToken.sign(keys, 0, 0, _rig.content.content_hash, floori(Time.get_unix_time_from_system()))
	assert_int(token.size()).is_equal(JoinToken.BYTES)
	_join(token)
	assert_bool(_rig.play()).is_true()
	assert_array(DevMatchToken.sign(JoinKeys.parse("", ""), 0, 0, _rig.content.content_hash, 0)).is_empty()
	assert_array(DevMatchToken.sign(keys, 9, 0, _rig.content.content_hash, 0)).is_empty()


func test_the_dev_entry_builds_the_match_once_playing() -> void:
	var dev: DevMatchOnline = auto_free(DevMatchOnline.new()) as DevMatchOnline
	dev.auto_start = false
	add_child(dev)
	dev.opts = DevMatchOptions.parse(PackedStringArray(["--possess=dart"]))
	dev._content = _rig.content
	var res: Result = dev.join_match(_rig.server.connect_client(), 0, PackedByteArray([1, 2, 3]))
	assert_bool(res.ok).override_failure_message(res.message).is_true()
	_rig.mc = dev.online
	for _i: int in 60:
		_rig.step()
		dev._process(1.0 / 60.0)
	assert_bool(dev.built).is_true()
	assert_object(dev.match_view).is_not_null()
	assert_object(dev.ui_host).is_not_null()
	assert_str(String(dev.flow.current_id)).is_equal(String(ScreenId.MATCH))
	assert_str(dev.ai_capture(1)).is_empty()
	_rig.server.close(_rig.session.peers()[0].link.conn, Transport.DisconnectReason.LOCAL_CLOSE)
	_rig.step(5)
	assert_str(String(dev.flow.current_id)).is_equal(String(ScreenId.RECONNECTING))


func test_the_dev_address_and_arguments() -> void:
	assert_object(DevMatchOnline.open_transport("nonsense")).is_null()
	assert_object(DevMatchOnline.open_transport("127.0.0.1:x")).is_null()
	var t: Transport = DevMatchOnline.open_transport("127.0.0.1:7999")
	assert_str(String(t.kind())).is_equal("enet")
	(t as ENetTransport).shutdown()
	var args: PackedStringArray = PackedStringArray(["--connect=h:1", "--slot=2"])
	assert_str(DevMatchOnline.arg_of(args, "connect", "")).is_equal("h:1")
	assert_str(DevMatchOnline.arg_of(args, "team", "0")).is_equal("0")


func test_frame_order_is_the_same_on_both_sources() -> void:
	var offline: MatchController = auto_free(MatchController.new()) as MatchController
	add_child(offline)
	assert_bool(offline.start(AppOnlineRig.setup_tiny(), _rig.content, true).ok).is_true()
	_assert_frame_order(offline, func() -> void: offline.advance(1.0 / float(_rig.content.rules.tick_hz)))
	_join()
	add_child(_mc)
	_mc.set_process(false)
	assert_bool(_rig.play()).is_true()
	_assert_frame_order(_mc, func() -> void: _rig.step())


## MatchView binds `mc` as is and one frame after one tick runs the 03 s10.2 steps in order.
func _assert_frame_order(mc: MatchController, tick: Callable) -> void:
	var cam: Camera3D = auto_free(Camera3D.new()) as Camera3D
	add_child(cam)
	cam.global_position = Vector3(0.0, 0.0, Sphere.PLANET_RADIUS + 600.0)
	var mv: MatchView = auto_free(MatchView.new()) as MatchView
	add_child(mv)
	assert_int(mv.bind(mc, _rig.content, cam)).is_equal(OK)
	mv.trace_on = true
	mv.camera_hook = func(_d: float) -> void: pass
	tick.call()
	mv._process(1.0 / 60.0)
	var want: PackedStringArray = PackedStringArray(["start", "override", "camera_hook", "planet", "entity_sync", "projectile_sync", "pool_updates", "audio"])
	assert_array(Array(mv.trace)).is_equal(Array(want))
	assert_int(mv.rebuilds).is_equal(0)
