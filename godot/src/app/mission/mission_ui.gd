class_name MissionUi extends Node
## APP-03: the mission's part of the running match on screen: the objective panel, the onboarding card and its host duties
## (ui/tutorial MODULE.md), pings and dialogue, the camera tier, the alert chip of the alert beat (R0 A-197) and the end of
## the mission (`ended`, once, with the Results block). It reads the `MissionSession` of the controller.

signal ended(summary: Dictionary)

const PROMPT_SCENE: String = "res://scenes/ui/onboarding_prompt.tscn"
const ALERT_BEAT: StringName = &"client:alert_jump"
const TIERS: Array[StringName] = [&"chase", &"tactical", &"commander"]   ## `CameraRig.Tier` order (06 s13)

var controller: MissionMatchController = null
var session: MissionSession = null
var rig: CameraRig = null
var ui_host: MatchUiHost = null
var hud: MissionHud = null
var prompt_view: OnboardingPromptView = null
var funnel_records: Array[Dictionary] = []   ## drained at the end; no sink yet (NET-40)
var finished: bool = false

var _forward: Callable = Callable()
var _wheel_dropped: bool = false
var _hold_left_s: float = -1.0
var _dialogue_left_s: float = 0.0
var _cursor_before: int = -1
var _beats: Array[OnboardingStep] = []


func bind(mc: MissionMatchController, p_rig: CameraRig, hud_root: Control, p_ui_host: MatchUiHost) -> void:
	controller = mc
	session = mc.mission
	rig = p_rig
	ui_host = p_ui_host
	hud = MissionHud.new()
	hud_root.add_child(hud)
	ScreenKit.on(hud.fly_requested, func() -> void: var _t: bool = session.take_offer(controller))
	var _a: int = mc.ticked.connect(_on_tick)
	var _b: int = mc.paused_changed.connect(_on_paused)
	var _c: int = rig.tier_changed.connect(_on_tier)
	if session.prompter != null:
		_bind_prompter(hud_root)
	_on_tier(int(rig.tier))
	_refresh()


func _bind_prompter(hud_root: Control) -> void:
	_beats = OnboardingBeats.steps(session.def.id)
	prompt_view = (load(PROMPT_SCENE) as PackedScene).instantiate() as OnboardingPromptView
	prompt_view.store = controller.bindings
	prompt_view.reduced_motion = rig.reduced_motion
	hud_root.add_child(prompt_view)
	prompt_view.bind(session.prompter)
	_on_class(controller.router.input_class())
	_on_glyphs(controller.router.current_glyph_set())
	ScreenKit.on(controller.router.input_class_changed, _on_class)
	ScreenKit.on(controller.router.glyph_set_changed, _on_glyphs)
	ScreenKit.on(controller.router.pilot_input, _on_pilot_input)
	ScreenKit.on(ui_host.feed_view.jump_requested, _on_jump)
	_forward = controller.router.rts_actions.out
	controller.router.rts_actions.out = _filter_intent


func _on_class(kind: int) -> void:
	session.prompter.set_input_class(kind)


func _on_glyphs(glyphs: StringName) -> void:
	prompt_view.glyph_set = glyphs


## The first strong pitch on the probe beat: a player who pulls the nose down gets invert pitch (06 s12).
func _on_pilot_input(input: PilotInput) -> void:
	if session.prompter.on_pitch(input.pitch) and App.settings != null:
		var _ok: bool = App.settings.set_value(&"invert_pitch", true)
		controller.apply_settings(App.settings.snapshot())


## O5: holding R3 to skip must not open the ping wheel; the wheel is dropped, opening and closing, while the skip is offered.
func _filter_intent(kind: StringName, payload: Dictionary) -> void:
	if kind == Intents.PING_WHEEL:
		if payload.get(Intents.K_OPEN, false) == true:
			_wheel_dropped = session.prompter.level() == OnboardingPrompter.Level.SKIP
			if _wheel_dropped:
				return
		elif _wheel_dropped:
			_wheel_dropped = false
			return
	_forward.call(kind, payload)


func _on_jump(_item: AlertItem) -> void:
	session.prompter.notify(ALERT_BEAT)


func _on_paused(on: bool) -> void:
	if on and session.prompter != null:
		session.prompter.hold_skip(false)   # a release missed while paused would skip on resume


func _on_tier(tier: int) -> void:
	if session.runtime != null:
		session.runtime.on_camera_tier(TIERS[tier])


func _process(delta: float) -> void:
	if controller == null or controller.is_paused():
		return
	if session.prompter != null and not finished:
		session.prompter.advance(delta)
		_free_cursor()
		_keep_alert_chip()
	if _dialogue_left_s > 0.0:
		_dialogue_left_s -= delta
		if _dialogue_left_s <= 0.0:
			hud.show_dialogue("")
	if _hold_left_s > 0.0:
		_hold_left_s -= delta
		if _hold_left_s <= 0.0 or not _at_alert_beat():
			_finish()


func _on_tick(_tick: int) -> void:
	for p: Dictionary in session.take_pings():
		var dir: Vector3 = p["dir"]
		var _i: AlertItem = ui_host.feed_view.feed.push(AlertKind.Kind.TEAMMATE_PING, 0, dir * Sphere.PLANET_RADIUS, ui_host.now_s)
	for key: String in session.take_dialogue():
		hud.show_dialogue(tr(StringName(key)))
		_dialogue_left_s = ScreenParams.param("mission_dialogue_s")
	_refresh()
	if finished or _hold_left_s > 0.0 or session.result() == MissionRuntime.Result.RUNNING:
		return
	# The alert beat follows the last objective of M1: a won mission waits for the tap, or `mission_beat_hold_s`.
	if session.result() == MissionRuntime.Result.WON and _at_alert_beat():
		_hold_left_s = ScreenParams.param("mission_beat_hold_s")
	else:
		_finish()


func _refresh() -> void:
	if session.runtime == null:
		return
	hud.show_state(session.runtime.objective_states(), session.def.fail)
	hud.show_offer(session.offer_id != 0)


func _at_alert_beat() -> bool:
	if session.prompter == null:
		return false
	var s: OnboardingStep = session.prompter.current()
	return s != null and s.done_on == ALERT_BEAT


## A-197: the beat needs a chip to tap. M1 has no enemy, so the host shows 06 s12's "Harvester under attack" itself,
## over the home Core, from the step before the beat.
func _keep_alert_chip() -> void:
	var s: OnboardingStep = session.prompter.current()
	var i: int = -1
	for n: int in _beats.size():
		if s != null and _beats[n].id == s.id:
			i = n
	if i < 0 or not (_beats[i].done_on == ALERT_BEAT or (i + 1 < _beats.size() and _beats[i + 1].done_on == ALERT_BEAT)):
		return
	for item: AlertItem in ui_host.feed_view.feed.items:
		if item.kind == AlertKind.Kind.HARVESTER_ATTACKED:
			return
	var core_def: int = ui_host.content.entity_index[&"core"]
	var core: int = MatchQueries.own_structure(controller.view(), controller.local_slot(), core_def)
	if core != 0:
		var _i: AlertItem = ui_host.feed_view.feed.push(AlertKind.Kind.HARVESTER_ATTACKED, 0, controller.view().pos(core), ui_host.now_s)
		ui_host.feed_view.refresh(ui_host.now_s)


## A pointer player with a captured cursor cannot click Skip.
func _free_cursor() -> void:
	var offered: bool = session.prompter.level() == OnboardingPrompter.Level.SKIP
	if offered and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_cursor_before = Input.mouse_mode
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif not offered and _cursor_before >= 0:
		Input.mouse_mode = _cursor_before as Input.MouseMode
		_cursor_before = -1


func _finish() -> void:
	finished = true
	_hold_left_s = -1.0
	var won: bool = session.result() == MissionRuntime.Result.WON
	if session.prompter != null:
		OnboardingBridge.sync(session.prompter, session.runtime.objective_states(), session.result())
		session.prompter.finish("completed" if won else "failed")
		funnel_records = session.funnel.drain()
	var summary: Dictionary = MissionOutcome.summary(session)
	if won:
		var _e: Error = CampaignProgress.record(session.id, StringName(str(summary["medal"])))
	_refresh()
	ended.emit(summary)


func _exit_tree() -> void:
	if _cursor_before >= 0:
		Input.mouse_mode = _cursor_before as Input.MouseMode
	if session != null and session.prompter != null and not finished:
		session.prompter.finish("quit")
		funnel_records = session.funnel.drain()
