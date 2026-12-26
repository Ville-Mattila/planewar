class_name SpectatorHost extends Node
## UX-42 (06 s7.7, R0 A-209): watching a match. It waits until the local player has nothing left to do (a replay; an
## invited spectator; `TEAM_OUT` online; the local team eliminated offline), then turns the running `MatchHost` into
## the spectator view: commands off (`MatchController.spectating`), no fog, the `SpectatorOverlay` on the HUD, and the
## orbit camera following a picked unit until the viewer pans (free camera). A replay adds play / seek / speed.

signal started

const SCENE: String = "res://scenes/ui/spectator_overlay.tscn"
const ROWS_PERIOD_S: float = 0.5

var match_host: MatchHost = null
var overlay: SpectatorOverlay = null
var active: bool = false
var following: int = 0               ## EntityId the camera follows, 0 = free camera
var listening: bool = true:          ## false while a menu screen is over the match (`MatchFlow`)
	set(value):
		listening = value
		if overlay != null:
			overlay.listening = value
var _free: bool = false
var _since_rows: float = ROWS_PERIOD_S


func _init(p_host: MatchHost) -> void:
	match_host = p_host
	name = "SpectatorHost"


## True when the local player of `mc` has only watching left.
static func should_spectate(mc: MatchController) -> bool:
	if mc is ReplayMatchController:
		return true
	if mc is MissionMatchController:   # the mission decides what losing means
		return false
	var online: OnlineMatchController = mc as OnlineMatchController
	if online != null:
		return online.client.welcome.slot == Protocol.SLOT_SPECTATOR or online.client.team_out()
	var me: MatchSlot = mc.setup.slot_of(mc.local_slot())
	var team: TeamStateView = mc.view().team_state(me.team) if me != null else null
	return team != null and team.eliminated


func _process(delta: float) -> void:
	var mc: MatchController = match_host.controller
	if mc == null or not mc.is_running() or not match_host.is_built():
		return
	if not active or not mc.spectating:   # a load starts a new world as a playing one
		if not should_spectate(mc):
			_stop()
			return
		_start(mc)
	_follow(mc)
	_show(mc, delta)


func _start(mc: MatchController) -> void:
	if mc.possessed_id != 0:   # before `spectating`, which refuses every command
		var _r: CommandResult = mc.submit(Command.release(mc.local_slot()))
	mc.spectating = true
	if not mc is OnlineMatchController and not mc is ReplayMatchController:
		mc.all_seeing = AllSeeingView.new(mc.world().view())
	if overlay == null:
		_build(mc)
	overlay.visible = true
	active = true
	_free = false
	following = 0
	_since_rows = ROWS_PERIOD_S
	step(1)
	started.emit()


func _stop() -> void:
	if not active:
		return
	active = false
	overlay.visible = false
	var _c: bool = overlay.close_list()
	match_host.orbit.controller.follow(match_host.orbit.controller.d_f, false)


func _build(mc: MatchController) -> void:
	overlay = (load(SCENE) as PackedScene).instantiate() as SpectatorOverlay
	overlay.replay = mc is ReplayMatchController
	overlay.listening = listening
	match_host.hud_root.add_child(overlay)
	var replayed: ReplayMatchController = mc as ReplayMatchController
	var online: OnlineMatchController = mc as OnlineMatchController
	if replayed != null:
		match_host.rig.names = replayed.names.duplicate()
	elif online != null:
		var w: WelcomeInfo = online.client.welcome
		for k: int in w.player_slot.size():
			match_host.rig.names[w.player_slot[k]] = w.player_name[k]
	ScreenKit.on(overlay.step_requested, step)
	ScreenKit.on(overlay.free_requested, toggle_free)
	ScreenKit.on(overlay.players_requested, toggle_players)
	ScreenKit.on(overlay.player_picked, pick_player)
	ScreenKit.on(match_host.ui_host.players_wanted, toggle_players)
	ScreenKit.on(mc.router.intent, _on_intent)
	var replay: ReplayMatchController = mc as ReplayMatchController
	if replay != null:
		ScreenKit.on(overlay.play_requested, replay.toggle_play)
		ScreenKit.on(overlay.seek_requested, func(dir: int) -> void:
			replay.seek_by(float(dir) * ScreenParams.param("spectate_seek_s"))
			match_host.match_view.entity_pool.invalidate())
		ScreenKit.on(overlay.speed_requested, func(dir: int) -> void: replay.cycle_speed(dir))


## The next (or previous) unit; the camera goes there.
func step(by: int) -> void:
	var mc: MatchController = match_host.controller
	follow_id(SpectatorModel.stepped(_targets(mc), following, by))


func pick_player(slot: int) -> void:
	var mc: MatchController = match_host.controller
	follow_id(SpectatorModel.target_of(mc.view(), _targets(mc), slot))


## Follows `id` (0 = stays where it is, free).
func follow_id(id: int) -> void:
	_free = id == 0
	following = id
	_tell_server(id)
	if id == 0:
		return
	var dir: Vector3 = match_host.controller.view().pos(id).normalized()
	match_host.rig.jump_to(dir, ScreenParams.param("spectate_follow_altitude_m"))


func toggle_free() -> void:
	if following != 0:
		_go_free()
	else:
		step(1)


func _go_free() -> void:
	_free = true
	following = 0
	_tell_server(0)
	match_host.orbit.controller.follow(match_host.orbit.controller.d_f, false)


## Online: SPECTATE_FOLLOW, so the server's interest centres on the same unit (NET-26).
func _tell_server(id: int) -> void:
	var online: OnlineMatchController = match_host.controller as OnlineMatchController
	if online != null:
		online.client.spectate(id)


func toggle_players() -> void:
	if not active:
		return
	if not overlay.close_list():
		_since_rows = ROWS_PERIOD_S
		_refresh_rows(match_host.controller)
		overlay.open_list()


## Back / Esc / B with the player list open closes it (06 s7.7).
func close_list() -> bool:
	return active and overlay.close_list()


## A pan, a fling or Home is the viewer taking the camera.
func _on_intent(kind: StringName, payload: Dictionary) -> void:
	if not active or following == 0:
		return
	if kind == Intents.CAM_PAN_GRAB or kind == Intents.CAM_HOME or (kind == Intents.CAM_PAN_VEL
			and payload.get(Intents.K_VEL, Vector2.ZERO) != Vector2.ZERO):
		_go_free()


func _targets(mc: MatchController) -> PackedInt32Array:
	var me: MatchSlot = mc.setup.slot_of(mc.local_slot())
	return SpectatorModel.targets(mc.view(), me.team if me != null else 0)


## Keeps the camera on the followed unit; when it dies the next one takes over.
func _follow(mc: MatchController) -> void:
	if _free:
		return
	if following == 0 or not mc.view().alive(following):
		var list: PackedInt32Array = _targets(mc)
		following = SpectatorModel.stepped(list, following, 1)
		if following == 0:
			return
		_tell_server(following)
		match_host.rig.jump_to(mc.view().pos(following).normalized(), ScreenParams.param("spectate_follow_altitude_m"))
	match_host.orbit.controller.follow(mc.view().pos(following).normalized())


func _show(mc: MatchController, delta: float) -> void:
	var replay: ReplayMatchController = mc as ReplayMatchController
	if replay != null:
		overlay.set_status(floori(replay.position_s()), floori(replay.length_s()))
		overlay.set_playback(replay.playing, replay.speed, replay.at_end())
	else:
		overlay.set_status(floori(mc.view().match_clock_s()))
	overlay.set_target(_target_text(mc))
	var touch: bool = mc.router.input_class() == InputClass.Kind.TOUCH
	var pad: bool = mc.router.input_class() == InputClass.Kind.GAMEPAD
	overlay.set_hint("" if touch else ("pad" if pad else "kbm"))
	_since_rows += delta
	if overlay.list_open and _since_rows >= ROWS_PERIOD_S:
		_refresh_rows(mc)


func _refresh_rows(mc: MatchController) -> void:
	_since_rows = 0.0
	overlay.set_rows(RosterModel.build(mc.view(), mc.local_slot(), match_host.rig.names), match_host.ui_host.def_names())


func _target_text(mc: MatchController) -> String:
	if following == 0 or not mc.view().alive(following):
		return tr(&"ui.spectator.free_camera")
	var unit: String = match_host.ui_host.def_names().get(mc.view().def_id(following), "?")
	var owner: int = mc.view().owner(following)
	return tr(&"ui.spectator.target").format({"unit": unit, "player": PilotedBadges.name_of(owner, match_host.rig.names)})
