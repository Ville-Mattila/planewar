class_name MatchController extends Node
## The offline match (UX-39, R0 C1-01 / C2-23; 01 s9.3, 04 s7): builds the world from a MatchSetup, holds one `ServerSession` with the
## shipped `AiDriver` and one bot per bot slot, and ticks it at `rules.tick_hz` on the main thread (`_physics_process`; TA-41 has the Thread). It
## owns the `InputRouter` (its own physics process is off: this node samples once per sim tick) and the `BindingStore` the mappers share. Each
## tick: sample -> the AssistStack output of the possessed entity as `Command.pilot` through `SimWorld.apply_command` (what `ServerIngress`
## does for a peer) -> `ServerSession.tick()` -> follow possession (router mode, assist context, render pose; the next sample sees it). Pause
## stops the accumulator and puts the router in MENU; save / load are `SimWorld.serialize` in a `MatchSave`, written by `SafeFile` (UX-42).
## The online source (APP-02) is `OnlineMatchController`, a replay (UX-42) `ReplayMatchController`: the same calls over a `ClientSession`.

signal ticked(tick: int)
signal possession_changed(id: int)
signal possess_requested(id: int)                  ## UX-67: the local player asked for `id` (the camera starts the possess move on the intent, 06 s5.4)
signal possess_rejected(id: int, result: CommandResult)   ## UX-67: the sim refused it (the camera plays the move back and shows the reason)
signal paused_changed(on: bool)

const MAX_CATCH_UP: int = 4   ## sim ticks per frame after a stall; the rest of the debt is dropped, never replayed
## The refusals the Save/Load entry words as "Saved by another game version" (`ui.save.incompatible`, R0 A-198).
const OTHER_VERSION: Array[SimSerialize.Status] = [SimSerialize.Status.OLD_FORMAT, SimSerialize.Status.NEWER_FORMAT,
	SimSerialize.Status.CONTENT_MISMATCH, SimSerialize.Status.HOOK_REFUSED]
const CHASE_HUD_SCENE: String = "res://scenes/ui/chase_hud.tscn"

var router: InputRouter = InputRouter.new()
var bindings: BindingStore = BindingStore.new()
var assists: AssistContextFiller = null
var render: LocalRenderPose = LocalRenderPose.new()
var setup: MatchSetup = null
var possessed_id: int = 0                 ## the local slot's possessed EntityId, 0 = commanding
var last_error: String = ""
var spectating: bool = false             ## UX-42: watching only (knocked out, spectator, replay): commands refused
var all_seeing: SimView = null          ## UX-42: the unfogged view of a knocked-out offline player
var hud_host: ChaseHudHost = null          ## UX-54: set by `attach_hud`

var _content: ContentSet = null
var _session: ServerSession = null
var _paused: bool = false
var _mode_before_pause: InputRouter.Mode = InputRouter.Mode.RTS
var _pending: PilotInput = null
var _acc: float = 0.0
var _period: float = 0.0
var _prefs: Dictionary = {}
var _profile: AssistProfile = null          ## UX-62: the live profile; its `theta_trim_deg` follows the possessed ship
var _tuning: Dictionary = {}               ## UX-62: plain snapshot of `assists.json` (the input lane never sees ContentDB)


func _init() -> void:
	router.name = "InputRouter"
	add_child(router)
	var _r: int = router.ready.connect(router.set_physics_process.bind(false))   # readiness turns it on: it eats RELEASE
	var _a: int = bindings.load_file()
	router.gamepad_mapper.bindings = bindings
	router.kbm_mapper.bindings = bindings
	router.ground_mapper.bindings = bindings
	var _b: int = router.pilot_input.connect(_on_pilot_input)
	var _c: int = router.intent.connect(_on_intent)
	var _d: int = router.input_class_changed.connect(_on_class_changed)


## Builds and starts the match; the Result carries the reason on failure (nothing is left half started).
func start(p_setup: MatchSetup, content: ContentSet, debug_commands: bool = false) -> Result:
	var w: SimWorld = MatchWorldBuilder.build_world(p_setup, content, debug_commands)
	if w == null:
		return Result.failure(ERR_CANT_CREATE, MatchWorldBuilder.last_error)
	var d: AiDriver = MatchWorldBuilder.make_driver(p_setup, content, w)
	if d == null:
		return Result.failure(ERR_CANT_CREATE, MatchWorldBuilder.last_error)
	MatchWorldBuilder.register_kit_units(w, d)
	_adopt(p_setup, content, w, d)
	return Result.success()


## Same session, other world: the bytes of `save_bytes()`; the Result says why a file is refused. ERR_FILE_UNRECOGNIZED: saved by
## another version, the Save/Load entry shows `ui.save.incompatible` (R0 B.41 A-198).
func load_bytes(bytes: PackedByteArray, content: ContentSet) -> Result:
	var s: MatchSave = MatchSave.unpack(bytes)
	if s == null:
		return Result.failure(ERR_FILE_CORRUPT, "not a match save")
	var ground: Terrain = _terrain_for(s.setup)
	var d: AiDriver = AiSession.make(content, ground, MatchWorldBuilder.map_dir(s.setup), Rng.new(s.setup.seed_value), s.setup.teams())
	if d == null:
		return Result.failure(ERR_CANT_CREATE, "AiSession.make: %s" % AiSession.last_error)
	var w: SimWorld = SimWorld.deserialize(s.world_bytes, content, d)
	if w == null:   # the running match (or none) is untouched: only a loaded world is adopted
		var st: SimSerialize.Status = SimSerialize.last_status
		var why: String = "world bytes refused: %s" % str(SimSerialize.Status.find_key(st))
		Log.warn(&"app", why)
		return Result.failure(ERR_FILE_UNRECOGNIZED if st in OTHER_VERSION else ERR_FILE_CORRUPT, why)
	_adopt(s.setup, content, w, d)
	return Result.success()


func _terrain_for(p_setup: MatchSetup) -> Terrain:
	if _session != null and setup != null and setup.map_id == p_setup.map_id:
		return _session.world().terrain()
	var t: Terrain = Terrain.new()
	var _e: Error = t.load_map(MatchWorldBuilder.map_dir(p_setup))
	return t


func _adopt(p_setup: MatchSetup, content: ContentSet, w: SimWorld, d: AiDriver) -> void:
	setup = p_setup
	_content = content
	_session = ServerSession.new(w, content, d)
	_session.map_id = String(p_setup.map_id)
	for s: MatchSlot in p_setup.slots:
		if s.kind == PlayerTable.KIND_BOT and s.difficulty != &"":   # a mission's slot without a bot has no commander
			_session.add_bot(s.slot, s.difficulty)
		elif s.kind == PlayerTable.KIND_HUMAN:
			_session.add_human_seat(s.slot, s.team)
	assists = AssistContextFiller.new(content)
	router.set_assist_context(assists.ctx)
	apply_settings(_prefs)
	_period = 1.0 / float(content.rules.tick_hz)
	_acc = 0.0
	_pending = null
	possessed_id = 0
	spectating = false
	all_seeing = null
	render.reset()
	if _paused:   # loading from the pause menu stays paused: resume continues in the loaded world
		_mode_before_pause = InputRouter.Mode.RTS
	else:
		router.set_mode(InputRouter.Mode.RTS)
	possession_changed.emit(0)
	# A load: the sim still holds the possession, the fresh session's table is empty. Seed it from the view, then follow.
	var ps: PlayerStateView = w.view().player_state(p_setup.local_slot)
	if ps != null and ps.possessed != 0 and p_setup.local_slot >= 0 and p_setup.local_slot < ServerSession.SLOTS:
		_session.possessed[p_setup.local_slot] = ps.possessed
		_follow_possession()
	App.offline_match = true
	if App.settings != null:
		SettingsApplier.apply_game_speed(App.settings.snapshot(), true)   # A11Y-15: offline matches only


func is_running() -> bool:
	return _session != null


func session() -> ServerSession:
	return _session


func world() -> SimWorld:
	return _session.world()


func view() -> SimView:
	return all_seeing if all_seeing != null else _session.world().view()


func terrain() -> Terrain:
	return _session.world().terrain()


## The events of the last tick (`SimWorld.drain_events`, drained once by the session).
func events() -> Array[SimEvent]:
	return _session.last_events


## The offline bots' driver (`MatchView` tells it the sun); null on a source without one (APP-02).
func ai() -> AiDriver:
	return _session.ai() if _session != null else null


## True when a foreign entity that left the viewer's visible set died (else it only went out of vision).
func removed_is_death(id: int) -> bool:
	return not view().alive(id)


func local_slot() -> int:
	return setup.local_slot


func tick() -> int:
	return _session.world().tick()


## Fraction of the current sim tick elapsed (0..1): the alpha of `render_pose`.
func alpha() -> float:
	return clampf(_acc / _period, 0.0, 1.0) if _period > 0.0 else 0.0


## Camera pose of the possessed entity between the last two ticks; identity while nothing is possessed (`render.has_pose`).
func render_pose(a: float) -> Transform3D:
	return render.sample(a)


## Re-reads the assist profile for the active input class and the settings snapshot (06 s2.4 prefs). Call on a settings
## change; the router class change calls it too. Offline matches are never ranked.
func apply_settings(prefs: Dictionary) -> void:
	_prefs = prefs
	_tuning = _content.assists.raw.duplicate(true) if _content != null and _content.assists != null else AssistProfile.default_tuning()
	_profile = AssistProfile.build_tuned(router.match_input_class(), router.input_class(), false, prefs, _tuning)
	_profile.theta_trim_deg = AssistProfile.theta_trim_for(_tuning, assists.ship_id() if assists != null else &"")
	router.set_assist_profile(_profile)


## UX-62: the live assist profile (numbers from the content's `assists.json`, trim of the possessed ship).
func assist_profile() -> AssistProfile:
	return _profile


func _on_class_changed(_kind: int) -> void:
	apply_settings(_prefs)


func _physics_process(delta: float) -> void:
	advance(delta)


## Frame driver: runs as many whole sim ticks as `delta` pays for (at most MAX_CATCH_UP), none while paused.
func advance(delta: float) -> void:
	if _session == null or _paused:
		return
	_acc += delta
	var n: int = 0
	while _acc >= _period and n < MAX_CATCH_UP:
		_acc -= _period
		tick_once()
		n += 1
	if _acc >= _period:
		_acc = fmod(_acc, _period)


## One sim tick, whatever the clock says (tests, fixed-step drivers).
func tick_once() -> void:
	if _session == null or _paused:
		return
	router.poll_gestures(Time.get_ticks_msec())
	router.emit_rts_tick(_period)
	_pending = null
	var _emitted: bool = router.emit_tick()
	_deliver_pilot()
	_session.tick()
	_follow_possession()
	ticked.emit(_session.world().tick())


func _on_pilot_input(input: PilotInput) -> void:
	_pending = input


func _deliver_pilot() -> void:
	if possessed_id == 0 or _pending == null:
		return
	var w: SimWorld = _session.world()
	if (_pending.buttons & PilotInput.RELEASE) != 0:   # offline twin of ClientSession: the sim ignores the bit (05 C9)
		var _x: CommandResult = release()
	var _r: CommandResult = w.apply_command(Command.pilot(setup.local_slot, w.tick() + 1, _pending))


## Possession table of the session -> router mode, assist context, render pose; then this tick's context and pose.
func _follow_possession() -> void:
	_follow(_session.possessed_of(setup.local_slot))


## The same for any source: `id` is the local slot's possessed entity, 0 = none.
func _follow(id: int) -> void:
	var v: SimView = view()
	if id != possessed_id:
		possessed_id = id
		assists.on_possess(id, v)
		_trim_for_possessed()
		router.assist_state.reset()
		render.reset()
		_apply_mode()
		possession_changed.emit(id)
	assists.fill(possessed_id, setup.local_slot, v, terrain(), _predicted_state())
	if possessed_id != 0 and v.alive(possessed_id):
		render.push(v.pos(possessed_id), v.basis(possessed_id))


## The possessed ship's predicted state for the assist context; null = the view's (APP-02's online source overrides).
func _predicted_state() -> ShipState:
	return null


## UX-62: the nose trim of the possessed ship (`theta_trim_overrides_deg` by ship id, else the default), on every possess.
func _trim_for_possessed() -> void:
	if _profile != null:
		_profile.theta_trim_deg = AssistProfile.theta_trim_for(_tuning, assists.ship_id())


func _apply_mode() -> void:
	var m: InputRouter.Mode = InputRouter.Mode.RTS
	if possessed_id != 0:
		match DefRanges.kind_of(view().def_id(possessed_id)):
			DefRanges.K_SHIP:
				m = InputRouter.Mode.FLIGHT
			DefRanges.K_GROUND:
				m = InputRouter.Mode.GROUND
			DefRanges.K_STRUCTURE:
				m = InputRouter.Mode.TURRET
	if _paused:
		_mode_before_pause = m
	else:
		router.set_mode(m)


func _on_intent(kind: StringName, payload: Dictionary) -> void:
	if not is_running() or spectating:
		return
	if kind == Intents.POSSESS and payload.has(Intents.K_ENTITY):
		var target: int = payload.get(Intents.K_ENTITY, 0)
		var _p: CommandResult = possess(target)
	elif kind == Intents.RELEASE:
		var _r: CommandResult = release()


## Possess `id` as the local slot; the sim answers at once and the POSSESSED event lands with the next tick.
func possess(id: int) -> CommandResult:
	possess_requested.emit(id)
	var r: CommandResult = submit(Command.possess(setup.local_slot, id))
	if r.code != CommandResult.Code.ACCEPTED:
		possess_rejected.emit(id, r)
	return r


func release() -> CommandResult:
	return submit(Command.release(setup.local_slot))


## Any other Command of the local slot (orders, builds, production) into the sim, as `ServerIngress` does for a peer.
func submit(cmd: Command) -> CommandResult:
	cmd.player = setup.local_slot
	if spectating:
		var no: CommandResult = CommandResult.new()
		no.code = CommandResult.Code.REJECTED_NO_RIGHTS
		return no
	return _session.world().apply_command(cmd)


func is_paused() -> bool:
	return _paused


## Pause stops the sim clock and puts the router in MENU; resume restores the mode of the moment (or the new one).
func set_paused(on: bool) -> void:
	if _session == null or on == _paused:
		return
	if on:
		_mode_before_pause = router.current_mode()
		router.set_mode(InputRouter.Mode.MENU)
	else:
		router.set_mode(_mode_before_pause)
		_acc = 0.0
	_paused = on
	paused_changed.emit(on)


func save_bytes() -> PackedByteArray:
	return MatchSave.pack(setup, _session.world().tick(), _session.world().serialize())


func save_file(path: String) -> Error:
	return SafeFile.write(path, save_bytes(), MatchSaves.whole)


func load_file(path: String, content: ContentSet) -> Result:
	if not FileAccess.file_exists(path):
		return Result.failure(ERR_FILE_NOT_FOUND, "no save at %s" % path)
	return load_bytes(FileAccess.get_file_as_bytes(path), content)


## UX-54: instantiates the Chase HUD under `root` (the HudRoot) and feeds it the active view, the possessed id and the Core
## shield end; layout follows the root's size, the profile its `profile_changed`. Nothing possessed hides every widget.
func attach_hud(root: HudRoot) -> ChaseHudHost:
	if hud_host != null:
		return hud_host   # single-call: a second attach returns the existing host, no second HUD or connections
	var hud: ChaseHud = (load(CHASE_HUD_SCENE) as PackedScene).instantiate() as ChaseHud
	root.add_child(hud)
	hud_host = ChaseHudHost.new()
	hud_host.name = "ChaseHudHost"
	hud_host.hud = hud
	add_child(hud_host)
	hud_host.bind_input(router, bindings)
	var _a: int = possession_changed.connect(_sync_hud)
	var _b: int = root.resized.connect(_layout_hud.bind(root))
	var _c: int = root.profile_changed.connect(_on_hud_profile)
	_layout_hud(root)
	hud.set_profile(root.profile)
	_sync_hud(possessed_id)
	return hud_host


func _sync_hud(id: int) -> void:
	if hud_host == null or not is_running():
		return
	hud_host.view = view()
	hud_host.local_player = setup.local_slot
	hud_host.possessed_id = id
	hud_host.shield_until_s = _content.match_rules.core_shield_until_s if _content.match_rules != null else 0.0
	hud_host.refresh()


func _layout_hud(root: HudRoot) -> void:
	hud_host.hud.layout(root.size)


func _on_hud_profile(p: UiScale.Profile) -> void:
	hud_host.hud.set_profile(p)
