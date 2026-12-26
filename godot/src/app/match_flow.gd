class_name MatchFlow extends Node
## APP-04: runs a match behind the screens. `launch` is the one entry for every source (`MatchRequest`): it moves the
## flow to LOADING, this node verifies the map, opens the match in a `MatchHost`, builds the view under the loading
## screen, draws it until the planet has settled and only then shows MATCH (an offline sim does not tick before that).
## PAUSE / SETTINGS pause it, RESULTS and the menu free it. A failure returns to the menu with a locale key `notice`.

enum Stage { IDLE, SHOWN, VERIFY, OPEN, WAIT, WARM, PLAY }

## Screens that keep the match alive; entering any other frees it.
const KEEP: Array[StringName] = [ScreenId.LOADING, ScreenId.MATCH, ScreenId.PAUSE, ScreenId.SETTINGS,
		ScreenId.SAVE_LOAD, ScreenId.RECONNECTING]
const NOTICE_FIRST_RUN: StringName = &"ui.menu.notice.first_mission_failed"
const NOTICE_FAILED: StringName = &"ui.menu.notice.load_failed"
const NOTICE_LOST: StringName = &"ui.menu.notice.lost"
const NOTICE_REFUSED: StringName = &"ui.menu.notice.refused"
const NOTICE_SAVE_FAILED: StringName = &"ui.pause.notice.save_failed"
const NOTICE_MATCH_OVER: StringName = &"ui.pause.notice.match_over"
const NOTICE_REPLAY_DAMAGED: StringName = &"ui.menu.notice.replay_damaged"   # A-213
const NOTICE_REPLAY_VERSION: StringName = &"ui.menu.notice.replay_version"

var flow: ScreenFlow = null
var boot: BootFlow = null
var host: MatchHost = null
var stage: Stage = Stage.IDLE
var request: MatchRequest = null
var warm_frames: int = 0
var end_delay_s: float = -1.0           ## test seam: >= 0 replaces screens.json `match_end_delay_s`

var _job: LoadingJob = null
var _waited_s: float = 0.0
var _ending_s: float = -1.0
var _result_args: Dictionary = {}
var _quiet: bool = false                  ## APP-03: a first run that cannot start its mission says so in one plain line


## The one way to start a match: offline, saved, online or a mission. False when the current screen has no LOADING edge.
static func launch(p_flow: ScreenFlow, p_request: MatchRequest) -> bool:
	return p_flow.go(ScreenId.LOADING, {"request": p_request})


func setup(p_flow: ScreenFlow, p_boot: BootFlow) -> void:
	flow = p_flow
	boot = p_boot
	flow.register(ScreenId.MATCH, func() -> FlowScreen: return MatchScreen.new())
	ScreenKit.on(flow.screen_changed, _on_screen_changed)


func _on_screen_changed(id: StringName, args: Dictionary) -> void:
	if not KEEP.has(id):
		close()
		return
	if host != null and host.spectator != null:
		host.spectator.listening = id == ScreenId.MATCH
	match id:
		ScreenId.LOADING:
			_begin(args)
		ScreenId.MATCH:
			_enter_match()
		ScreenId.PAUSE:
			_pause_sim()
		ScreenId.RECONNECTING:
			_wire_reconnecting()
		ScreenId.SAVE_LOAD:
			_wire_save_load()


## Ends the match and frees everything it made.
func close() -> void:
	stage = Stage.IDLE
	request = null
	_job = null
	_ending_s = -1.0
	if boot != null:
		boot.pause_host = null
		boot.match_online = false
		boot.match_replay = false
	if host != null:
		host.controller.router.set_mode(InputRouter.Mode.MENU)
		var online: OnlineMatchController = host.controller as OnlineMatchController
		if online != null:
			online.leave()
		host.process_mode = Node.PROCESS_MODE_DISABLED
		remove_child(host)
		host.queue_free()
		host = null


# --- loading ---------------------------------------------------------------------------------------------------------

func _begin(args: Dictionary) -> void:
	close()
	var given: Variant = args.get("request")
	if given is MatchRequest:
		request = given
	elif args.has("mission"):
		request = MissionEntry.request(args)
	_quiet = args.get("first_run") == true
	_cover_loading()
	stage = Stage.SHOWN
	warm_frames = 0
	_waited_s = 0.0


## The loading screen is translucent; the match warms up behind an opaque backdrop.
func _cover_loading() -> void:
	var screen: ScreenHost = flow.current as ScreenHost
	if screen == null:
		return
	var back: ColorRect = ColorRect.new()
	back.color = UiTokens.UI_BG_0
	back.set_anchors_preset(Control.PRESET_FULL_RECT)
	screen.add_child(back)
	screen.move_child(back, 0)
	var loading: LoadingScreen = screen.inner as LoadingScreen
	if loading != null:
		ScreenKit.on(loading.leave_requested, leave)


## APP-03: a mission is over. Shows Results with its `mission` block after the usual match-end delay.
func end_with(mission: Dictionary) -> void:
	if host == null or _ending_s >= 0.0:
		return
	var c: MatchController = host.controller
	var won: bool = mission.get("won") == true
	var team: int = c.setup.slot_of(c.local_slot()).team
	_result_args = _results_args({"winner_team": team if won else -1, "end_reason": 0, "tick": c.tick()})
	_result_args["mission"] = mission
	_ending_s = end_delay_s if end_delay_s >= 0.0 else ScreenParams.param("match_end_delay_s")


func _fail(error: Error = FAILED) -> void:
	if request != null and request.source == MatchRequest.Source.SAVED:   # Continue after the probe said it loads
		leave(SaveMenu.refusal(request.save_path, error, ContentDB.content_set()))
		return
	leave(NOTICE_FIRST_RUN if _quiet else NOTICE_FAILED)


## Back to the main menu, with `notice` (a locale key) on it when something went wrong.
func leave(notice: StringName = &"") -> void:
	var args: Dictionary = ScreenRoutes.args_for(ScreenId.MAIN_MENU, boot)
	if notice != &"":
		args["notice"] = String(notice)
	var _s: bool = flow.start(ScreenId.MAIN_MENU, args)


func _process(delta: float) -> void:
	match stage:
		Stage.SHOWN:
			if request == null:   # a mission with no file, or a LOADING entry without a request
				_fail()
				return
			stage = Stage.VERIFY   # one frame drawn before anything that blocks
		Stage.VERIFY:
			_verify()
		Stage.OPEN:
			_open()
		Stage.WAIT:
			_wait(delta)
		Stage.WARM:
			_warm()
		Stage.PLAY:
			_count_down(delta)


func _verify() -> void:
	if _job == null:
		var map: StringName = request.map_id()   # once: a save is read and unpacked for it
		if map == &"":
			if request.source == MatchRequest.Source.ONLINE or request.source == MatchRequest.Source.REPLAY:   # open says why
				stage = Stage.OPEN
			else:
				_fail()
			return
		_job = LoadingJob.new()
		var _b: Error = _job.begin(MatchWorldBuilder.MAPS_ROOT + String(map))
	var done: bool = _job.step()
	_progress(_job.progress(), 0.0)
	if done:
		if _job.error() != OK:
			_fail()
		else:
			stage = Stage.OPEN


func _open() -> void:
	host = MatchHost.new()
	host.quality = boot.quality
	if boot.settings != null:
		var prefs: Dictionary = boot.settings.snapshot()
		host.reduced_motion = prefs.get("reduced_motion", false) == true
		host.pip_2d = prefs.get("pip_2d", false) == true
	add_child(host)
	var res: Result = host.open(request, ContentDB.content_set())
	if not res.ok:
		Log.warn(&"match", "start failed: %s" % res.message)
		if request.source == MatchRequest.Source.REPLAY:
			leave(NOTICE_REPLAY_VERSION if res.error == ERR_FILE_UNRECOGNIZED else NOTICE_REPLAY_DAMAGED)
		else:
			_fail(res.error)
		return
	boot.match_online = host.controller is OnlineMatchController
	boot.match_replay = host.controller is ReplayMatchController
	if boot.settings != null:
		host.controller.apply_settings(boot.settings.snapshot())
	if boot.match_online:
		var online: OnlineMatchController = host.controller as OnlineMatchController
		ScreenKit.on(online.match_ended, _on_online_ended)
		ScreenKit.on(online.match_resumed, _on_online_resumed)
	else:
		host.process_mode = Node.PROCESS_MODE_DISABLED   # no sim tick, no input until MATCH shows
		if request.source != MatchRequest.Source.REPLAY:
			host.add_autosave(ScreenParams.param("autosave_interval_s"))
	stage = Stage.WAIT


func _wait(delta: float) -> void:
	_progress(1.0, 0.0)
	if not host.controller.is_running():
		_waited_s += delta
		var limit: float = ContentDB.match_rules.load_timeout_s
		if _waited_s > limit:
			_fail()
		return
	if not boot.match_online:
		host.controller.tick_once()   # tick 1: poses and vision exist for the first frames
	if host.build_view() != OK:
		_fail()
		return
	host.process_mode = Node.PROCESS_MODE_INHERIT
	host.controller.process_mode = Node.PROCESS_MODE_INHERIT if boot.match_online else Node.PROCESS_MODE_DISABLED
	host.set_hud_shown(false)
	stage = Stage.WARM


## Draws the view under the loading screen: at least `warm_frames`, then until no planet chunk is queued.
func _warm() -> void:
	warm_frames += 1
	var least: int = int(ScreenParams.param("warm_frames"))
	_progress(1.0, float(warm_frames) / float(maxi(least, 1)))
	# Online: the first keyframe may trail PLAYING, so MATCH also waits until the view holds the world.
	var shown: bool = not boot.match_online or not host.controller.view().structures().is_empty()
	if warm_frames >= least and (shown and host.planet_settled() or warm_frames >= int(ScreenParams.param("warm_frames_max"))):
		stage = Stage.PLAY
		if not flow.go(ScreenId.MATCH):
			_fail()


func _progress(map01: float, warm01: float) -> void:
	var screen: ScreenHost = flow.current as ScreenHost
	var loading: LoadingScreen = screen.inner as LoadingScreen if screen != null else null
	if loading != null:
		loading.model.set_progress(map01, warm01)


## UX-42: the Save/Load screen over the paused match (`SaveMenu`).
func _wire_save_load() -> void:
	var screen: ScreenHost = flow.current as ScreenHost
	var inner: SaveLoadScreen = screen.inner as SaveLoadScreen if screen != null else null
	if inner != null and host != null:
		SaveMenu.wire(flow, inner, host.controller, ContentDB.content_set(), _ending_s >= 0.0)


# --- match -----------------------------------------------------------------------------------------------------------

func _enter_match() -> void:
	if host == null or not host.is_built():
		return
	host.controller.process_mode = Node.PROCESS_MODE_INHERIT
	host.set_hud_shown(true)
	host.controller.set_paused(false)
	if boot.match_online:
		(host.controller as OnlineMatchController).set_overlay(false)
	if boot.settings != null:
		host.controller.apply_settings(boot.settings.snapshot())   # changes made in the pause menu's Settings
	boot.pause_host = host.ui_host
	var screen: MatchScreen = flow.current as MatchScreen
	screen.back_first = host.command.close_top   # Esc / Android back close the topmost thing first
	screen.pad_back = host.command.overlay_open
	ScreenKit.on(screen.pause_requested, _pause)
	if not host.command.pause_requested.is_connected(_pause):
		var _p: int = host.command.pause_requested.connect(_pause)
	if not host.controller.ticked.is_connected(_on_ticked):
		var _a: int = host.controller.ticked.connect(_on_ticked)
	if host.mission_ui != null and not host.mission_ui.ended.is_connected(end_with):
		var _b: int = host.mission_ui.ended.connect(end_with)


## PAUSE: an offline sim stops; an online match runs on with neutral input.
func _pause_sim() -> void:
	if host == null:
		return
	host.controller.set_paused(true)
	_add_perf_toggle()
	if boot.match_online:
		(host.controller as OnlineMatchController).set_overlay(true)


func _pause() -> void:
	var _g: bool = flow.go(ScreenId.PAUSE)


## Start toggles the pause menu; pad B reaches the screens through the router's BACK and `ScreenFlow`.
func _unhandled_input(event: InputEvent) -> void:
	var pad: InputEventJoypadButton = event as InputEventJoypadButton
	if pad == null or not pad.pressed or host == null or pad.button_index != JOY_BUTTON_START:
		return
	if flow.current_id == ScreenId.MATCH:
		_pause()
	elif flow.current_id == ScreenId.PAUSE:
		var screen: ScreenHost = flow.current as ScreenHost
		var _b: bool = screen.pop_via(flow)
	else:
		return
	get_viewport().set_input_as_handled()


## TA-32: the keyboard-free twin of F3, a corner button of the pause menu.
func _add_perf_toggle() -> void:
	var screen: ScreenHost = flow.current as ScreenHost
	if screen == null or boot.perf == null:
		return
	var b: Button = ScreenKit.button(tr(&"ui.pause.item.perf"))
	b.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, int(ScreenParams.param("match_pause_margin_du")))
	b.grow_vertical = Control.GROW_DIRECTION_BEGIN
	ScreenKit.on(b.pressed, boot.perf.toggle)
	screen.add_child(b)


func _on_ticked(_tick: int) -> void:
	if boot.match_online or _ending_s >= 0.0 or host.mission_ui != null or host.controller is ReplayMatchController:   # a mission ends through `end_with`
		return
	for e: SimEvent in host.controller.events():
		if e.kind == SimEvent.Kind.MATCH_END:
			_result_args = _offline_result()
			_ending_s = end_delay_s if end_delay_s >= 0.0 else ScreenParams.param("match_end_delay_s")


func _count_down(delta: float) -> void:
	if _ending_s < 0.0 or flow.current_id != ScreenId.MATCH:
		return
	_ending_s -= delta
	if _ending_s <= 0.0:
		var _s: bool = flow.start(ScreenId.RESULTS, _result_args)


func _offline_result() -> Dictionary:
	var c: MatchController = host.controller
	var w: SimWorld = c.world()
	return _results_args(MatchResults.offline(w.match_result(), w.judge().end_reason(), c.setup))


func _results_args(result: Dictionary) -> Dictionary:
	var medals: Array = []
	for m: MedalDef in ContentDB.medals:
		medals.append(String(m.id))
	var c: MatchController = host.controller
	return {"result": result, "local_slot": c.local_slot(),
			"local_team": -1 if c.local_slot() == Protocol.SLOT_SPECTATOR else c.setup.slot_of(c.local_slot()).team,
			"medal_order": medals, "offline_only": true}


# --- online ----------------------------------------------------------------------------------------------------------

func _on_online_ended(outcome: StringName, reason: int) -> void:
	var online: OnlineMatchController = host.controller as OnlineMatchController
	if not [ScreenId.MATCH, ScreenId.PAUSE, ScreenId.SETTINGS, ScreenId.RECONNECTING].has(flow.current_id) \
			or (outcome != OnlineMatchController.MATCH_END and outcome != OnlineMatchController.LOST):
		leave(NOTICE_REFUSED if outcome == OnlineMatchController.REFUSED else
				(NOTICE_LOST if outcome == OnlineMatchController.GAVE_UP else NOTICE_FAILED))
		return
	if flow.current_id == ScreenId.PAUSE or flow.current_id == ScreenId.SETTINGS:
		var _m: bool = flow.start(ScreenId.MATCH)
	if outcome == OnlineMatchController.MATCH_END:
		var info: MatchEndInfo = online.client.match_result
		var args: Dictionary = _results_args(MatchResults.online(info, online.setup) if info != null else
				{"end_reason": reason, "winner_team": -1})
		var _r: bool = OnlineScreens.resume(flow)
		var _g: bool = flow.go(ScreenId.RESULTS, args)
	else:
		var _o: bool = OnlineScreens.route(flow, outcome, reason, online.client.local_player, online.client.team)


func _on_online_resumed() -> void:
	var _r: bool = OnlineScreens.resume(flow)


func _wire_reconnecting() -> void:
	var screen: ScreenHost = flow.current as ScreenHost
	var inner: ReconnectScreen = screen.inner as ReconnectScreen if screen != null else null
	if inner != null:
		ScreenKit.on(inner.leave_requested, leave)
