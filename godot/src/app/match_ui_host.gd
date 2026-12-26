class_name MatchUiHost extends Node
## UX-69 (06 s7.4 / s7.6, R0 C3-21): hosts the UX-23 parts of a running match. Every ALERT `SimEvent` of every sim tick goes
## to the `AlertFeed` (its `AlertFeedView` is refreshed at 4 Hz; a row tap runs `AlertJump.plan` and moves the camera through
## `CameraRig.jump_to`; in Chase the plan is a PiP request, `pip_requested`). A `GhostWatcher` turns the viewer's visibility
## losses into ROSTER_REMOVE(OUT_OF_VISION) for the `GhostTracker`, drawn by `GhostMarkers`. After the UX-67 death cam hands
## back (`CameraRig.death_cam_done`) the `ReembodimentChooserView` opens for the dead unit's class; its choice possesses the
## nearest unit of that class or puts the camera over the Core (Commander for CORE, Tactical for the default). UX-70: the Roster
## panel (`RosterPanel`) opens from the ROSTER intent (P), the pause item Players (`on_pause_item`) and the chooser's Roster
## choice (closing it without a pick falls back to Tactical over the Core); a pick possesses the teammate's unit. Quick Fly is the `Intents.QUICK_FLY` input action: the best own ship is possessed through the controller
## (so the possess move plays), or `toast` says there is none. Clock: `now_s` runs with the match (not while paused).
## UX-15 (06 s5.6): the `PipView` top-left of the HUD (`PipCamera` target state, `PipPolicy` 3D or 2D schematic by the
## `quality` tier). `pip_requested` shows the alert for its seconds; a P0/P1 alert in the focus cell flashes the border; a tap
## cycles the target in Chase and jumps the camera to it in Tactical / Commander. The feed sits under the PiP.

signal pip_requested(pos: Vector3, seconds: float)
signal toast(text: String)
signal players_wanted             ## UX-42: the Roster was asked for while spectating (the overlay's list shows instead)

const FEED_PERIOD_S: float = 0.25      ## 4 Hz
const GHOST_EVERY_TICKS: int = 3
const FEED_POS: Vector2 = Vector2(0.0, 72.0)   ## du, under the status row of the Chase HUD
const CHOOSER_POS: Vector2 = Vector2(320.0, 80.0)
const FEED_GAP: float = 4.0
const PIP_POS: Vector2 = Vector2(0.0, 52.0)    ## du, 06 s4.4 (under the top bar); the feed moves below it
const FEED_SCENE: String = "res://scenes/ui/alert_feed.tscn"
const CHOOSER_SCENE: String = "res://scenes/ui/reembodiment_chooser.tscn"
const ROSTER_SCENE: String = "res://scenes/ui/roster_panel.tscn"

var controller: MatchController = null
var content: ContentSet = null
var rig: CameraRig = null
var feed_view: AlertFeedView = null
var chooser_view: ReembodimentChooserView = null
var roster_panel: RosterPanel = null
var watcher: GhostWatcher = null
var markers: GhostMarkers = null
var now_s: float = 0.0
var last_jump: AlertJump = null
var jumps: int = 0
var quality: QualityManager = null        ## UX-15: set before `bind`; its tier picks the PiP mode (none = the HIGH 3D PiP)
var pip: PipView = null
var pip_cam: PipCamera = null
var pip_policy: PipPolicy = null

var _since_feed: float = 0.0
var _last_def: int = -1
var _roster_from_chooser: bool = false


## `hud_root` hosts the two widgets, `world` the ghost rings (any Node3D of the match).
func bind(mc: MatchController, p_rig: CameraRig, hud_root: Control, world: Node3D, p_content: ContentSet) -> void:
	controller = mc
	content = p_content
	rig = p_rig
	feed_view = (load(FEED_SCENE) as PackedScene).instantiate() as AlertFeedView
	feed_view.position = FEED_POS
	hud_root.add_child(feed_view)
	chooser_view = (load(CHOOSER_SCENE) as PackedScene).instantiate() as ReembodimentChooserView
	chooser_view.position = CHOOSER_POS
	hud_root.add_child(chooser_view)
	roster_panel = (load(ROSTER_SCENE) as PackedScene).instantiate() as RosterPanel
	hud_root.add_child(roster_panel)
	var _h: int = roster_panel.unit_picked.connect(_on_roster_pick)
	var _i: int = roster_panel.closed.connect(_on_roster_closed)
	watcher = GhostWatcher.new(mc.setup.slot_of(mc.local_slot()).team)
	markers = GhostMarkers.new()
	markers.tracker = watcher.tracker
	world.add_child(markers)
	var _a: int = mc.ticked.connect(_on_ticked)
	var _b: int = mc.possession_changed.connect(_on_possession)
	_build_pip(hud_root)
	var _c: int = mc.router.intent.connect(_on_intent)
	var _d: int = feed_view.jump_requested.connect(on_jump)
	var _e: int = rig.death_cam_done.connect(_on_death_cam_done)
	var _f: int = chooser_view.chooser.chosen.connect(_on_chosen)
	if hud_root is HudRoot:
		var _g: int = (hud_root as HudRoot).profile_changed.connect(feed_view.set_profile)
		feed_view.set_profile((hud_root as HudRoot).profile)
		var _j: int = (hud_root as HudRoot).profile_changed.connect(_on_profile)
		_on_profile((hud_root as HudRoot).profile)


func _process(delta: float) -> void:
	if controller == null or controller.is_paused():
		return
	now_s += delta
	_since_feed += delta
	if _since_feed >= FEED_PERIOD_S:
		_since_feed = 0.0
		feed_view.refresh(now_s)
	markers.update(now_s)


func _on_ticked(tick: int) -> void:
	for e: SimEvent in controller.events():
		var item: AlertItem = feed_view.feed.on_event(e, now_s)
		if item != null and feed_view.is_node_ready():
			feed_view.refresh(now_s)
		if item != null:
			var _f: bool = pip_cam.on_alert(item.pos, item.priority)
	if tick % GHOST_EVERY_TICKS == 0:
		watcher.observe(controller.view(), now_s, controller.removed_is_death)
		var core: int = _own_core()
		if core != 0:
			pip_cam.set_home(controller.view().pos(core))


# --- alert jump ------------------------------------------------------------------------------------------------------

## A row was tapped (06 s7.4): Tactical / Commander jump, the Chase PiP, or the peek safety release and then the jump.
func on_jump(item: AlertItem) -> void:
	var core: int = _own_core()
	var core_pos: Vector3 = controller.view().pos(core) if core != 0 else Vector3.ZERO
	var ctx: AlertJump.Context = AlertJump.Context.CHASE
	match rig.tier:
		CameraRig.Tier.TACTICAL:
			ctx = AlertJump.Context.TACTICAL
		CameraRig.Tier.COMMANDER:
			ctx = AlertJump.Context.COMMANDER
	last_jump = AlertJump.plan(item, ctx, core_pos, core)
	jumps += 1
	match last_jump.action:
		AlertJump.Action.PIP:
			pip_requested.emit(last_jump.pos, last_jump.pip_s)
		AlertJump.Action.RELEASE_THEN_JUMP:
			var _r: CommandResult = controller.release()
			_jump(last_jump.pos)
		_:
			_jump(last_jump.pos)


func _jump(pos: Vector3) -> void:
	if pos != Vector3.ZERO:
		rig.jump_to(pos.normalized())


func _own_core() -> int:
	var def: int = _core_def()
	return MatchQueries.own_structure(controller.view(), controller.local_slot(), def)


# --- re-embodiment chooser -------------------------------------------------------------------------------------------

func _on_possession(id: int) -> void:
	if id != 0:
		_last_def = controller.view().def_id(id)
		chooser_view.chooser.open = false   # a unit is flown, by whatever way: the overlay and its keys go
		chooser_view.visible = false


func _on_death_cam_done(wreck: Vector3) -> void:
	if _last_def < 0 or controller.spectating:
		return
	var team: int = controller.setup.slot_of(controller.local_slot()).team
	chooser_view.unit_name = _def_name(_last_def)
	chooser_view.open(controller.view(), controller.local_slot(), team, _last_def, wreck)


func _on_chosen(choice: ReembodimentChooser.Choice, _cmd: Command) -> void:
	var chooser: ReembodimentChooser = chooser_view.chooser
	if choice == ReembodimentChooser.Choice.SAME_CLASS and chooser.same_class_id >= 0:
		var _r: CommandResult = controller.possess(chooser.same_class_id)
		return
	if choice == ReembodimentChooser.Choice.ROSTER:
		_roster_from_chooser = true
		open_roster()
		return
	var core: int = _own_core()
	if core == 0:
		return
	var alt: float = CameraIntentDriver.COMMANDER_SNAP_ALTITUDE if choice == ReembodimentChooser.Choice.CORE else OrbitController.HOME_ALTITUDE
	rig.jump_to(controller.view().pos(core).normalized(), alt)


func _core_def() -> int:
	var d: int = content.entity_index.get(&"core", -1)
	return d


func _def_name(def: int) -> String:
	for k: StringName in content.entity_index:
		if content.entity_index[k] == def:
			return String(k).replace("_", " ").capitalize()
	return ""


# --- picture-in-picture (UX-15) --------------------------------------------------------------------------------------

func _build_pip(hud_root: Control) -> void:
	var tuning: CameraTuning = CameraTuning.load_file()
	pip_cam = PipCamera.new(tuning)
	pip_cam.reduced_motion = rig.reduced_motion
	pip_policy = PipPolicy.new()
	_configure_pip(tuning)
	pip = PipView.new()
	pip.position = PIP_POS
	pip.view_source = controller.view
	pip.fov_deg = tuning.num("chase", "fov_deg", 70.0)
	pip.bind(pip_cam, pip_policy, controller.terrain(), controller.setup.slot_of(controller.local_slot()).team)
	pip.set_profile(UiScale.Profile.REGULAR)
	hud_root.add_child(pip)
	feed_view.position = Vector2(FEED_POS.x, PIP_POS.y + pip.size.y + FEED_GAP)
	var _t: int = pip.tapped.connect(_on_pip_tapped)
	var _r: int = pip_requested.connect(_on_pip_requested)
	if quality != null:
		var _q: int = quality.tier_changed.connect(_on_quality)
	_apply_pip_tier()
	if App.settings != null:   # 06 s9.3: pip_2d / battery_saver, now and on every change
		apply_prefs(App.settings.snapshot())
		var _s: int = App.settings.changed.connect(_on_setting)


func _on_setting(_key: StringName) -> void:
	apply_prefs(App.settings.snapshot())


func _configure_pip(tuning: CameraTuning) -> void:
	var probe: QualityProbe = quality.probe if quality != null and quality.probe != null else QualityProbe.new()
	var id: StringName = quality.current.id if quality != null and quality.current != null else &"high"
	pip_policy.configure(tuning, id, probe.is_mobile, probe.is_web_mobile)


func _apply_pip_tier() -> void:
	pip.target_fps = 60
	if quality != null and quality.current != null:
		pip.target_fps = roundi(Def.num(quality.current.raw.get("target_fps", 60)))
	if pip.is_node_ready():
		pip.apply_policy()


func _on_quality(_tier: QualityTierDef, _reason: StringName) -> void:
	_configure_pip(CameraTuning.load_file())
	_apply_pip_tier()


## The `pip_2d` / `battery_saver` settings (06 s9.3): either forces the 2D schematic.
func apply_prefs(prefs: Dictionary) -> void:
	pip_policy.force_2d = prefs.get("pip_2d", false) == true or prefs.get("battery_saver", false) == true


func _on_pip_requested(pos: Vector3, seconds: float) -> void:
	pip_cam.show_alert(pos, seconds)


## Chase: the tap cycles the target; Tactical / Commander: it jumps the camera to the target (06 s5.6).
func _on_pip_tapped() -> void:
	if rig.tier == CameraRig.Tier.CHASE:
		var _t: PipCamera.Target = pip_cam.cycle()
	else:
		rig.jump_to(pip_cam.focus_dir())


func _on_profile(p: UiScale.Profile) -> void:
	pip.set_profile(p)
	feed_view.position = Vector2(FEED_POS.x, PIP_POS.y + pip.size.y + FEED_GAP)


# --- Quick Fly -------------------------------------------------------------------------------------------------------

func _on_intent(kind: StringName, _payload: Dictionary) -> void:
	if kind == Intents.QUICK_FLY:
		var _id: int = quick_fly()
	elif kind == Intents.ROSTER:
		toggle_roster()


# --- roster panel (UX-70) --------------------------------------------------------------------------------------------

## Opens the Roster panel over the live match (06 s7.7); the lobby names are the camera rig's slot names.
func open_roster() -> void:
	if controller.spectating:
		players_wanted.emit()
		return
	roster_panel.open(controller.view(), controller.local_slot(), rig.names, def_names())


## Def ordinal -> display name, as the Roster and the spectator overlay show a unit.
func def_names() -> Dictionary:
	var defs: Dictionary = {}
	for k: StringName in content.entity_index:
		defs[content.entity_index[k]] = String(k).replace("_", " ").capitalize()
	return defs


func toggle_roster() -> void:
	if roster_panel.is_open:
		roster_panel.close()
	else:
		open_roster()


## The pause menu's Players item (06 s8 Pause).
func on_pause_item(id: StringName) -> bool:
	if id != &"players":
		return false
	open_roster()
	return true


func _on_roster_pick(entity: int) -> void:
	_roster_from_chooser = false
	var v: SimView = controller.view()
	var flown_by: int = v.possessor(entity)
	var ask: bool = flown_by >= 0 and flown_by != controller.local_slot() \
			and v.team(entity) == controller.setup.slot_of(controller.local_slot()).team
	var r: CommandResult = controller.submit(CommandPayload.simple(controller.local_slot(), Command.Kind.REQUEST_POSSESS,
			entity)) if ask else controller.possess(entity)
	if r.code != CommandResult.Code.ACCEPTED:
		toast.emit(tr(&"ui.roster.unavailable"))
	elif ask:
		toast.emit(tr(&"ui.roster.handover_asked"))


## UX-15: the selection bar's pin button (UX-72) puts `entity`'s place on the PiP; 0 removes the pin.
func pin_pip(entity: int) -> void:
	pip_cam.pin(controller.view().pos(entity) if entity != 0 and controller.view().alive(entity) else Vector3.ZERO)


func _on_roster_closed() -> void:
	if not _roster_from_chooser:
		return
	_roster_from_chooser = false
	var core: int = _own_core()
	if core != 0 and controller.possessed_id == 0:
		rig.jump_to(controller.view().pos(core).normalized(), OrbitController.HOME_ALTITUDE)


## 06 s7.6: possesses the best own ship no human flies; 0 and a toast when there is none.
func quick_fly() -> int:
	if controller.spectating:
		return 0
	var v: SimView = controller.view()
	var team: int = controller.setup.slot_of(controller.local_slot()).team
	var core: int = _own_core()
	var focus: Vector3 = rig.orbit.controller.d_f * Sphere.PLANET_RADIUS if rig.tier != CameraRig.Tier.CHASE else v.pos(controller.possessed_id)
	if core != 0 and focus == Vector3.ZERO:
		focus = v.pos(core)
	var id: int = QuickFly.pick(v, team, focus)
	if id < 0:
		toast.emit(tr(&"ui.quickfly.none"))
		return 0
	var _r: CommandResult = controller.possess(id)
	return id
