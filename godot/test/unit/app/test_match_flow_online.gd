extends GdUnitTestSuite
## APP-04 (acceptance_append): the online source through the real screens over LocalTransport: connectors reconnect, a
## drop shows RECONNECTING without a death cam, a second loss is reported, the end of the 120 s window returns to the menu
## with its reason; winner and refusal come from the decoded messages.

const PATH: String = "user://test_match_flow_online.cfg"
const SETTINGS: String = "user://test_match_flow_online_settings.cfg"
const FRAMES_MAX: int = 600

var _root: BootRoot
var _rig: AppOnlineRig
var _online: bool = true
var _scale: float = 1.0
var _fps: int = 0

var _app_settings: SettingsStore      # booting sets App.settings; a leaked game_speed reaches other suites (UX-42)

func before_test() -> void:
	AppSavesBox.open("flow_online")
	_app_settings = App.settings
	_scale = Engine.time_scale
	_fps = Engine.max_fps
	_online = true
	var _s: Error = BootPrefs.new(PATH).complete_intro(&"18_plus")
	_root = BootRoot.new()
	_root.auto_run = false
	add_child(_root)
	_root.boot.prefs = BootPrefs.new(PATH)
	_root.boot.benchmark_enabled = false
	_root.boot.settings_path = SETTINGS
	await _root.boot.run(_root)
	_rig = AppOnlineRig.new()


func after_test() -> void:
	App.settings = _app_settings
	_root.match_flow.close()
	_root.queue_free()
	await get_tree().process_frame
	_rig = null
	Engine.time_scale = _scale
	Engine.max_fps = _fps
	for p: String in [PATH, SETTINGS]:
		var _e: Error = DirAccess.remove_absolute(p)
	AppSavesBox.close()


func _connect() -> Transport:
	return _rig.server.connect_client() if _online else null


## Server tick, client tick (the controller's own `_process` is off) and one drawn frame.
func _step() -> void:
	_rig.step()
	await get_tree().process_frame


func _until(cond: Callable) -> bool:
	for _i: int in FRAMES_MAX:
		if cond.call():
			return true
		await _step()
	return false


func _join() -> bool:
	var request: MatchRequest = MatchRequest.online(_rig.server.connect_client(), 0, PackedByteArray([1, 2, 3]), [_connect])
	if not MatchFlow.launch(_root.flow, request):
		return false
	for _i: int in FRAMES_MAX:
		if _root.match_flow.host != null:
			break
		await get_tree().process_frame
	_rig.mc = _root.match_flow.host.controller as OnlineMatchController
	_rig.mc.set_process(false)
	return await _until(func() -> bool: return _root.flow.current_id == ScreenId.MATCH)


func _drop() -> void:
	_rig.server.close(_rig.session.peers()[0].link.conn, Transport.DisconnectReason.LOCAL_CLOSE)


func test_two_losses_reconnect_without_a_death_cam_and_the_window_ends_in_the_menu() -> void:
	assert_bool(await _join()).is_true()
	var mc: OnlineMatchController = _rig.mc
	assert_int(mc.client.reconnect.connectors.size()).is_equal(1)
	assert_object(mc.client.match_result).is_null()
	assert_int(mc.winner_team()).is_equal(-1)
	var dart: int = _rig.spawn_dart()
	var _p: CommandResult = mc.possess(dart)
	assert_bool(await _until(func() -> bool: return mc.possessed_id == dart)).is_true()
	var lost: Array[StringName] = []
	var _a: int = mc.match_ended.connect(func(o: StringName, _r: int) -> void: lost.append(o))
	for round_no: int in 2:
		_drop()
		assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.RECONNECTING)).is_true()
		assert_int(mc.possessed_id).is_equal(0)
		assert_int(mc.submit(Command.release(0)).code).is_equal(CommandResult.Code.REJECTED_PHASE)
		assert_bool(_root.match_flow.host.rig.in_death_cam()).is_false()
		assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.MATCH)).is_true()
		assert_bool(_root.match_flow.host.rig.in_death_cam()).is_false()
		assert_int(lost.size()).is_equal(round_no + 1)
		assert_str(String(lost.back())).is_equal(String(OnlineMatchController.LOST))
	_online = false
	_drop()
	assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.RECONNECTING)).is_true()
	_rig.clock.advance_ms(ClientReconnect.WINDOW_MS)
	assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.MAIN_MENU)).is_true()
	assert_str(String(lost.back())).is_equal(String(OnlineMatchController.GAVE_UP))
	var menu: MainMenuScreen = (_root.flow.current as ScreenHost).inner as MainMenuScreen
	assert_str(menu.status_text()).is_equal(tr(&"ui.menu.notice.lost"))
	assert_object(_root.match_flow.host).is_null()


func test_a_refusal_carries_the_servers_code_and_leaving_from_pause_frees_the_match() -> void:
	assert_bool(await _join()).is_true()
	var mc: OnlineMatchController = _rig.mc
	var codes: Array[int] = []
	var _a: int = mc.possess_rejected.connect(func(_id: int, r: CommandResult) -> void: codes.append(r.code))
	var core: int = MatchQueries.own_structure(mc.view(), 0, _rig.content.entity_index[&"core"])
	assert_int(core).is_not_equal(0)   # MATCH hands over only once the view holds the world
	var _p: CommandResult = mc.possess(core)
	assert_bool(await _until(func() -> bool: return not codes.is_empty())).is_true()
	assert_int(codes[0]).is_equal(mc._asked_code)
	var flying: int = _rig.spawn_dart()
	var _q: CommandResult = mc.possess(flying)
	assert_bool(await _until(func() -> bool: return mc.possessed_id == flying)).is_true()
	assert_bool(_root.flow.back()).is_true()
	assert_int(mc.router.current_mode()).is_equal(InputRouter.Mode.MENU)
	assert_float(mc.client.pilot_input.thrust).is_equal(0.0)
	var tick: int = mc.tick()
	await _step()
	await _step()
	assert_int(mc.tick()).is_greater(tick)
	var _r: bool = ScreenRoutes.on_pause_item(_root.flow, _root.boot, &"resume")
	assert_int(mc.router.current_mode()).is_equal(InputRouter.Mode.FLIGHT)
	assert_bool(_root.flow.back()).is_true()
	var pause: PauseScreen = (_root.flow.current as ScreenHost).inner as PauseScreen
	assert_bool(pause.button_of(&"save").disabled).is_true()
	assert_bool(mc.is_paused()).is_false()
	var _l: bool = ScreenRoutes.on_pause_item(_root.flow, _root.boot, &"leave")
	assert_object(_root.match_flow.host).is_null()
	assert_int(mc.client.state).is_equal(ClientSession.State.ENDED)


## An authoritative MATCH_END as the server writes it: team 1 won.
func _send_match_end() -> void:
	var r: MatchResult = MatchResult.new()
	r.tick = _rig.world.view().tick()
	r.winner_team = 1
	r.structure_value = PackedInt32Array([10, 20])
	var p: PlayerResult = PlayerResult.new()
	p.slot = 1
	p.kills = 4
	r.players = [p]
	var bytes: PackedByteArray = MatchEndMsg.encode(r, Protocol.MatchEndReason.SURRENDER, 2, PackedByteArray())
	_rig.server.send(_rig.session.peers()[0].link.conn, Protocol.CH_CONTROL, bytes, true)


func test_a_match_end_reaches_results_from_the_match_and_from_pause(from_pause: bool, _test_parameters := [[false], [true]]) -> void:
	assert_bool(await _join()).is_true()
	var mc: OnlineMatchController = _rig.mc
	var seen: Array[int] = []
	var _a: int = mc.match_ended.connect(func(_o: StringName, _r: int) -> void:
		seen.append(mc.winner_team())
		seen.append(mc.events()[0].team))
	if from_pause:
		assert_bool(_root.flow.back()).is_true()
	_send_match_end()
	assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.RESULTS)).is_true()
	assert_array(seen).is_equal([1, 1])
	var results: ResultsScreen = (_root.flow.current as ScreenHost).inner as ResultsScreen
	assert_int(results.data.winner_team).is_equal(1)
	assert_int(results.data.value_of(1)).is_equal(20)
	assert_int(results.data.rows[0].kills).is_equal(4)
	assert_object(_root.match_flow.host).is_null()


func test_another_commands_refusal_is_not_taken_for_the_possess() -> void:
	assert_bool(await _join()).is_true()
	var mc: OnlineMatchController = _rig.mc
	var codes: Array[int] = []
	var _a: int = mc.possess_rejected.connect(func(_id: int, r: CommandResult) -> void: codes.append(r.code))
	var core: int = MatchQueries.own_structure(mc.view(), 0, _rig.content.entity_index[&"core"])
	var _p: CommandResult = mc.possess(core)
	_rig.clock.advance_tick()
	_rig.session.tick()   # the server answers the POSSESS; another command's refusal arrives right behind it
	var other: int = Protocol.ResultCode.REJECTED_PHASE
	_rig.server.send(_rig.session.peers()[0].link.conn, Protocol.CH_CONTROL,
			PossessCodec.encode_result(mc._asked_seq + 100, other, 0), true)
	mc.tick_once()
	assert_bool(await _until(func() -> bool: return not codes.is_empty())).is_true()
	assert_int(codes[0]).is_not_equal(other)
	assert_int(codes.size()).is_equal(1)


func test_a_possess_in_flight_when_the_link_drops_is_not_reported() -> void:
	assert_bool(await _join()).is_true()
	var mc: OnlineMatchController = _rig.mc
	var codes: Array[int] = []
	var _a: int = mc.possess_rejected.connect(func(_id: int, r: CommandResult) -> void: codes.append(r.code))
	var core: int = MatchQueries.own_structure(mc.view(), 0, _rig.content.entity_index[&"core"])
	var _p: CommandResult = mc.possess(core)
	_drop()   # before the server ever answers
	assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.RECONNECTING)).is_true()
	assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.MATCH)).is_true()
	for _i: int in Prediction.REQUEST_TIMEOUT_TICKS + 10:   # past the prediction's own give-up
		await _step()
	assert_array(codes).is_empty()


func test_the_results_rows_come_from_the_decoded_match_end() -> void:
	var info: MatchEndInfo = MatchEndInfo.new()
	info.winner_team = 1
	info.reason = Protocol.MatchEndReason.SURRENDER
	info.structure_value = PackedInt64Array([10, 20])
	var row: MatchEndRow = MatchEndRow.new()
	row.slot = 1
	row.kills = 4
	info.players = [row]
	var data: ResultsData = ResultsData.from_dict(MatchResults.online(info, AppOnlineRig.setup_tiny()))
	assert_int(data.winner_team).is_equal(1)
	assert_int(data.value_of(1)).is_equal(20)
	assert_int(data.rows[0].team).is_equal(1)
	assert_int(data.rows[0].kills).is_equal(4)
	assert_str(data.rows[0].player_name).is_equal(tr(&"ui.match.name.bot").format({"n": 2}))


# --- UX-42 invited spectator ------------------------------------------------------

func _spectator_peer() -> ServerPeer:
	for p: ServerPeer in _rig.session.peers():
		if p.spectating:
			return p
	return null


func test_an_invited_spectator_watches_and_the_server_learns_where_it_looks() -> void:
	var request: MatchRequest = MatchRequest.watch(_rig.server.connect_client(), PackedByteArray(), [_connect])
	assert_bool(MatchFlow.launch(_root.flow, request)).is_true()
	for _i: int in FRAMES_MAX:
		if _root.match_flow.host != null:
			break
		await get_tree().process_frame
	_rig.mc = _root.match_flow.host.controller as OnlineMatchController
	_rig.mc.set_process(false)
	for _i: int in 700:                        # an unverified spectator is 10 s behind (SP4)
		if _root.flow.current_id == ScreenId.MATCH:
			break
		await _step()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.MATCH))
	var host: MatchHost = _root.match_flow.host
	assert_bool(await _until(func() -> bool: return host.spectator.active)).is_true()
	var mc: OnlineMatchController = _rig.mc
	assert_bool(mc.spectating).is_true()
	assert_int(mc.local_slot()).is_equal(Protocol.SLOT_SPECTATOR)
	assert_int(mc.submit(Command.release(0)).code).is_equal(CommandResult.Code.REJECTED_NO_RIGHTS)
	for _i: int in 30:
		await _step()
	var peer: ServerPeer = _spectator_peer()
	assert_int(peer.interest.focus_cell).is_greater_equal(0)
	host.spectator.follow_id(0)
	var want: PackedInt32Array = InterestFeed.hint(host.rig.tier, host.orbit.controller.d_f, host.orbit.controller.altitude())
	for _i: int in 30:
		await _step()
	assert_int(peer.interest.camera_tier).is_equal(want[0])


func _spectating() -> bool:
	var spec: SpectatorHost = _root.match_flow.host.spectator
	return spec != null and spec.active and spec.overlay.visible and _rig.mc.spectating


func test_a_team_that_is_out_watches_at_once_and_again_after_a_reconnect() -> void:
	_rig = AppOnlineRig.new(AppOnlineRig.setup_three())
	assert_bool(await _join()).is_true()
	assert_bool(_spectating()).is_false()
	var view: SimView = _rig.world.view()
	for id: int in view.structures():
		if view.team(id) == 0:
			var _c: CommandResult = _rig.world.apply_command(CommandPayload.debug_set(0, id, CommandPayload.SET_HP, 0.0))
	assert_bool(await _until(_spectating)).is_true()
	assert_str(String(_root.flow.current_id)).is_equal(String(ScreenId.MATCH))
	_drop()
	assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.RECONNECTING)).is_true()
	assert_bool(await _until(func() -> bool: return _root.flow.current_id == ScreenId.MATCH)).is_true()
	assert_bool(await _until(_spectating)).is_true()
	for _i: int in 30:
		await _step()
	assert_bool(_spectating()).is_true()
	assert_int(_rig.mc.submit(Command.release(0)).code).is_equal(CommandResult.Code.REJECTED_NO_RIGHTS)


## R0 A-212: a player, not only a spectator, gets tier B where the Commander camera looks.
func test_a_player_in_the_commander_camera_is_served_at_its_focus() -> void:
	assert_bool(await _join()).is_true()
	for _i: int in 30:
		await _step()
	var host: MatchHost = _root.match_flow.host
	var core: Vector3 = _rig.world.view().pos(_rig.world.view().structures()[0]).normalized()
	host.rig.jump_to(core.rotated(core.cross(Vector3.UP).normalized(), 0.4), 4000.0)
	assert_int(host.rig.tier).is_equal(CameraRig.Tier.COMMANDER)
	for _i: int in 90:
		await _step()
	var peer: ServerPeer = _rig.session.peers()[0]
	assert_bool(peer.spectating).is_false()
	assert_int(peer.interest.camera_tier).is_equal(InterestClient.CameraTier.COMMANDER)
	assert_int(peer.interest.focus_cell).is_equal(Sphere.cell_of(host.orbit.controller.d_f, Sphere.GRID_INTEREST))
