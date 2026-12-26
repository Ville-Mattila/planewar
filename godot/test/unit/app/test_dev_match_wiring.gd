extends GdUnitTestSuite
## UX-69: dev_match hosts what UX-23 / ART-17 / TA-31 built: one event in, one visible effect out per hooked system (shield
## dome, smoke puff, alert feed row and jump, fog ghost ring, re-embodiment chooser, Quick Fly), the quality manager bound to the
## match view, the moving sun told to the bots' economy.

var _dev: DevMatch
var _c: ContentSet


func before_test() -> void:
	_c = Ai16Kit.content()
	if ContentDB.content_set() == null:   # QuickFly / RtsParams read the autoload
		assert_bool(ContentDB.load_all().ok).is_true()
	_dev = auto_free(DevMatch.new()) as DevMatch
	_dev.auto_start = false
	add_child(_dev)
	var o: DevMatchOptions = DevMatchOptions.parse(PackedStringArray(["--map=cradle", "--bots=1", "--difficulty=easy", "--seed=7"]))
	var res: Result = _dev.start(o, _c)
	assert_bool(res.ok).override_failure_message(res.message).is_true()


func _frames(n: int) -> void:
	for _i: int in n:
		_dev.controller.advance(1.0 / float(_c.rules.tick_hz))
		_dev.match_view._process(1.0 / 60.0)
		_dev.ui_host._process(1.0 / 60.0)


func _spawn_dart(team: int, owner: int, dir: Vector3, alt: float) -> int:
	var sd: ShipDef = _c.ships[(_c.entity_index[&"dart"] as int) - DefRanges.SHIP_BASE]
	var fwd: Vector3 = dir.cross(Vector3.UP).normalized()
	var cmd: Command = CommandPayload.debug_spawn(0, (_c.entity_index[&"dart"] as int), owner, team, dir * (Sphere.PLANET_RADIUS + alt), fwd * sd.v_cruise, fwd)
	assert_int(_dev.controller.world().apply_command(cmd).code).is_equal(CommandResult.Code.ACCEPTED)
	_dev.controller.tick_once()
	for e: SimEvent in _dev.controller.events():
		if e.kind == SimEvent.Kind.SPAWN and DefRanges.kind_of(_dev.controller.view().def_id(e.a)) == DefRanges.K_SHIP and _dev.controller.view().owner(e.a) == owner and _dev.controller.view().team(e.a) == team:
			return e.a
	return 0


func _core_dir() -> Vector3:
	return _dev._core_dir()


func _inject(ev: SimEvent) -> void:
	_dev.controller.session().last_events = [ev]
	_dev.controller.ticked.emit(_dev.controller.tick())


func test_quality_manager_is_bound_to_the_match_view() -> void:
	assert_object(_dev.match_view.quality).is_same(_dev.quality)
	assert_that(_dev.match_view.tier.id).is_equal(_dev.quality.current.id)
	assert_bool(_dev.quality.monitoring).is_true()


func test_core_shield_dome_shows() -> void:
	_frames(30)
	assert_int(_dev.match_view.vfx_b.domes.visible_count()).is_greater(0)


func test_damaged_ship_puffs_smoke() -> void:
	_frames(5)
	var cam: Vector3 = _dev.camera.global_position
	var id: int = _spawn_dart(0, 0, cam.normalized(), cam.length() - Sphere.PLANET_RADIUS - 300.0)   # 300 m in front of the lens
	assert_int(id).is_not_equal(0)
	assert_int(_dev.controller.world().apply_command(CommandPayload.debug_set(0, id, CommandPayload.SET_HP, 1.0)).code).is_equal(CommandResult.Code.ACCEPTED)
	_frames(30)
	assert_int(_dev.match_view.vfx_b.puffs.emitted).is_greater(0)
	assert_int(_dev.match_view.vfx_b.puffs.live_count()).is_greater(0)


func test_alert_event_makes_a_feed_row_and_a_row_tap_jumps() -> void:
	var ev: SimEvent = SimEvent.new()
	ev.kind = SimEvent.Kind.ALERT
	ev.a = AlertKind.Kind.BASE_UNDER_ATTACK
	ev.pos = _core_dir() * Sphere.PLANET_RADIUS
	_inject(ev)
	var feed: AlertFeed = _dev.ui_host.feed_view.feed
	assert_int(feed.items.size()).is_equal(1)
	assert_int(feed.rows(_dev.ui_host.now_s, 6).size()).is_equal(1)
	var row: Button = _dev.ui_host.feed_view.get_child(3) as Button   # filter, lanes, banner, then the rows
	assert_bool(row.visible).is_true()
	assert_str(row.text).is_not_empty()
	_dev.rig.tier = CameraRig.Tier.TACTICAL
	_dev.ui_host.on_jump(feed.items[0])
	assert_int(_dev.ui_host.last_jump.action).is_equal(AlertJump.Action.JUMP_SELECT)
	assert_bool(_dev.rig.is_moving()).is_true()
	assert_float(_dev.rig.orbit.controller.d_f.distance_to(_core_dir())).is_less(0.01)


func test_enemy_leaving_vision_leaves_a_ghost_ring_and_a_death_leaves_none() -> void:
	var w: GhostWatcher = _dev.ui_host.watcher
	var seen: GhostMockView = GhostMockView.new()
	var leaves: int = EntityId.make(40, 1)
	var dies: int = EntityId.make(41, 1)
	seen.add(leaves, 1, Vector3(0.0, 0.0, Sphere.PLANET_RADIUS + 50.0))
	seen.add(dies, 1, Vector3(60.0, 0.0, Sphere.PLANET_RADIUS + 50.0))
	w.observe(seen, 1.0)
	assert_int(w.tracker.count()).is_equal(0)
	seen.hidden[leaves] = true   # alive, no longer visible: ROSTER_REMOVE OUT_OF_VISION
	w.observe(seen, 2.0)
	assert_int(w.tracker.count()).is_equal(1)
	assert_bool(w.tracker.has(leaves)).is_true()
	_frames(1)
	assert_int(_dev.ui_host.markers.shown).is_equal(1)
	seen.dead[dies] = true   # dies while visible: DEATH, no ghost
	w.observe(seen, 2.5)
	assert_int(w.tracker.count()).is_equal(1)
	assert_bool(w.tracker.has(dies)).is_false()
	_frames(1)
	assert_int(_dev.ui_host.markers.shown).is_equal(1)


func test_chooser_opens_after_the_death_cam_and_a_choice_moves_the_camera() -> void:
	var id: int = _spawn_dart(0, 0, _core_dir(), 400.0)
	assert_int(_dev.controller.possess(id).code).is_equal(CommandResult.Code.ACCEPTED)
	_dev.controller.tick_once()
	_dev.controller.router.intent.emit(Intents.RELEASE, {})
	_dev.controller.tick_once()
	var spare: int = _spawn_dart(0, 0, _core_dir(), 600.0)
	assert_int(spare).is_not_equal(0)
	_dev.rig.death_cam_done.emit(_dev.controller.view().pos(id))
	var ch: ReembodimentChooserView = _dev.ui_host.chooser_view
	assert_bool(ch.visible).is_true()
	assert_bool(ch.chooser.open).is_true()
	assert_bool(ch.chooser.available(ReembodimentChooser.Choice.SAME_CLASS)).is_true()
	assert_bool(ch.chooser.choose(1)).is_true()   # the Core: Commander over it
	assert_bool(ch.visible).is_false()
	assert_float(_dev.rig.orbit.controller.altitude()).is_greater(OrbitMath.TACTICAL_A_MAX)
	assert_bool(_dev.rig.is_moving()).is_true()


func test_chooser_default_after_ten_seconds_is_tactical_over_the_core() -> void:
	var id: int = _spawn_dart(0, 0, _core_dir(), 400.0)
	assert_int(_dev.controller.possess(id).code).is_equal(CommandResult.Code.ACCEPTED)
	_dev.controller.tick_once()
	_dev.rig.death_cam_done.emit(Vector3(0.0, 0.0, Sphere.PLANET_RADIUS))
	_dev.ui_host.chooser_view.chooser.tick(RtsParams.param("chooser_timeout_s") + 0.1)
	assert_bool(_dev.ui_host.chooser_view.visible).is_false()
	assert_bool(_dev.rig.orbit.controller.is_tactical()).is_true()


func test_quick_fly_intent_possesses_the_best_own_ship() -> void:
	var id: int = _spawn_dart(0, 0, _core_dir(), 400.0)
	assert_int(id).is_not_equal(0)
	_dev.on_key(DevMatch.KEY_QUICK_FLY)
	_dev.controller.tick_once()
	assert_int(_dev.controller.possessed_id).is_not_equal(0)
	assert_int(_dev.controller.view().owner(_dev.controller.possessed_id)).is_equal(0)


func test_quick_fly_without_a_ship_toasts() -> void:
	var texts: Array[String] = []
	var _c1: int = _dev.ui_host.toast.connect(func(t: String) -> void: texts.append(t))
	for sid: int in _dev.controller.view().ships():
		if _dev.controller.view().team(sid) == 0:
			var _r: CommandResult = _dev.controller.world().apply_command(CommandPayload.debug_set(0, sid, CommandPayload.SET_KILL, 1.0))
	_dev.controller.tick_once()
	assert_int(_dev.ui_host.quick_fly()).is_equal(0)
	assert_int(texts.size()).is_equal(1)


func _alert(kind: int, p: Vector3) -> AlertItem:
	var ev: SimEvent = SimEvent.new()
	ev.kind = SimEvent.Kind.ALERT
	ev.a = kind
	ev.pos = p
	_inject(ev)
	return _dev.ui_host.feed_view.feed.items[_dev.ui_host.feed_view.feed.items.size() - 1]


func test_pip_hangs_top_left_over_the_feed_and_follows_the_quality_tier() -> void:
	var h: MatchUiHost = _dev.ui_host
	assert_object(h.pip).is_not_null()
	assert_vector(h.pip.position).is_equal(MatchUiHost.PIP_POS)
	assert_float(h.feed_view.position.y).is_greater_equal(h.pip.position.y + h.pip.size.y)
	assert_int(h.pip_policy.mode()).is_equal(PipPolicy.Mode.SCHEMATIC if _dev.quality.current.id == &"low" else PipPolicy.Mode.RENDER_3D)
	assert_int(h.pip.target_fps).is_equal(roundi(Def.num(_dev.quality.current.raw.get("target_fps", 60))))
	h.apply_prefs({"pip_2d": true})
	assert_int(h.pip_policy.mode()).is_equal(PipPolicy.Mode.SCHEMATIC)
	h.apply_prefs({"battery_saver": false, "pip_2d": false})
	assert_bool(h.pip_policy.force_2d).is_false()


func test_settings_pip_2d_and_battery_saver_force_the_2d_pip() -> void:
	var h: MatchUiHost = _dev.ui_host
	var store: SettingsStore = SettingsStore.new("user://ux15_test_settings.cfg")
	var old: SettingsStore = App.settings
	App.settings = store
	assert_bool(store.set_value(&"pip_2d", true)).is_true()
	h._on_setting(&"pip_2d")
	assert_bool(h.pip_policy.force_2d).is_true()
	assert_bool(store.set_value(&"pip_2d", false)).is_true()
	assert_bool(store.set_value(&"battery_saver", true)).is_true()
	h._on_setting(&"battery_saver")
	assert_bool(h.pip_policy.force_2d).is_true()
	assert_bool(store.set_value(&"battery_saver", false)).is_true()
	h._on_setting(&"battery_saver")
	assert_bool(h.pip_policy.force_2d).is_false()
	App.settings = old
	DirAccess.remove_absolute("user://ux15_test_settings.cfg")


func test_a_chase_alert_row_opens_the_pip_on_the_alert_for_ten_seconds() -> void:
	var h: MatchUiHost = _dev.ui_host
	var far: Vector3 = (_core_dir() + Vector3.UP * 0.3).normalized() * Sphere.PLANET_RADIUS
	var item: AlertItem = _alert(AlertKind.Kind.BASE_UNDER_ATTACK, far)
	_dev.rig.tier = CameraRig.Tier.CHASE
	var asked: Array[float] = []
	var _c1: int = h.pip_requested.connect(func(_p: Vector3, s: float) -> void: asked.append(s))
	h.on_jump(item)
	assert_array(asked).is_equal([10.0])
	assert_int(h.pip_cam.target).is_equal(PipCamera.Target.LAST_ALERT)
	assert_float(h.pip_cam.focus_dir().distance_to(far.normalized())).is_less(0.001)
	h.pip._process(10.5)
	assert_int(h.pip_cam.target).is_equal(PipCamera.Target.HOME)


func test_pip_tap_cycles_in_chase_and_jumps_the_camera_in_tactical() -> void:
	var h: MatchUiHost = _dev.ui_host
	var spot: Vector3 = (_core_dir() + Vector3.UP * 0.3).normalized()
	h.pip_cam.pin(spot * Sphere.PLANET_RADIUS)
	h.pip_cam.target = PipCamera.Target.HOME
	_dev.rig.tier = CameraRig.Tier.CHASE
	h.pip.tapped.emit()
	assert_int(h.pip_cam.target).is_equal(PipCamera.Target.PINNED)
	_dev.rig.tier = CameraRig.Tier.TACTICAL
	h.pip.tapped.emit()
	assert_bool(_dev.rig.is_moving()).is_true()
	assert_float(_dev.rig.orbit.controller.d_f.distance_to(spot)).is_less(0.01)


func test_a_p0_alert_in_the_pip_cell_flashes_its_border_and_one_elsewhere_does_not() -> void:
	var h: MatchUiHost = _dev.ui_host
	var home: Vector3 = _core_dir() * Sphere.PLANET_RADIUS
	var _a: AlertItem = _alert(AlertKind.Kind.BASE_UNDER_ATTACK, (_core_dir() + Vector3.UP * 0.5).normalized() * Sphere.PLANET_RADIUS)
	assert_bool(h.pip_cam.is_flashing()).is_false()
	var near: AlertItem = _alert(AlertKind.Kind.BASE_UNDER_ATTACK, home)
	assert_int(near.priority).is_less_equal(1)
	assert_bool(h.pip_cam.is_flashing()).is_true()


func test_moving_sun_reaches_the_bots_economy_and_the_sky_through_the_match_view() -> void:
	var sun: DevMatch = auto_free(DevMatch.new()) as DevMatch
	sun.auto_start = false
	add_child(sun)
	var o: DevMatchOptions = DevMatchOptions.parse(PackedStringArray(["--map=cradle", "--bots=1", "--difficulty=easy", "--seed=7", "--sun=600"]))
	assert_bool(sun.start(o, _c).ok).is_true()
	var eco: EconomyManager = MatchSun.economy_of(sun.controller.session().ai())
	assert_object(eco).is_not_null()
	assert_float(eco.sun_period_s).is_equal(600.0)   # told by MatchView, nothing here calls tell_bots
	sun.match_view._process(1.0 / 60.0)
	var d0: Vector3 = sun.match_view.sun_dir
	for _i: int in 300:
		sun.controller.tick_once()
	sun.match_view._process(1.0 / 60.0)
	assert_float(sun.match_view.sun_dir.distance_to(d0)).is_greater(0.05)
	var rules: MatchRules = MatchWorldBuilder.rules_for(sun.controller.setup, _c)
	assert_float(sun.match_view.sun_dir.distance_to(MatchSun.dir_at(rules, sun.controller.tick()))).is_less(0.0001)
	assert_float(eco.sun_period_s).is_equal(600.0)
	assert_float(_dev.match_view.sun_dir.distance_to(Vector3.BACK)).is_less(0.0001)   # the default match keeps the fixed sun
	assert_float(MatchSun.dir_at(rules, 99).distance_to(SunPath.dir_at(600.0, 99.0 / float(_c.rules.tick_hz)))).is_less(0.0001)


func test_earth_clock_follows_the_match_view_clock_and_resets_when_it_leaves() -> void:
	## FEAT-32: removing the `_follow_sun` call or the `_exit_tree` reset in MatchView fails this test.
	EarthClock.reset()
	var mv: MatchView = _dev.match_view
	var rules: MatchRules = mv._rules
	rules.core_exposure_s = float(_dev.controller.tick() + 60) / float(rules.tick_hz) * 2.0   # tick 60 into the match = 50 %
	_frames(60)
	var expect: float = EarthClock.progress(float(_dev.controller.tick()) / float(rules.tick_hz), rules.core_exposure_s)
	assert_float(expect).is_less(1.0)
	assert_float(EarthClock.current_progress()).is_greater(0.0)
	assert_float(EarthClock.current_progress()).is_equal_approx(expect, 0.0001)
	var parent: Node = mv.get_parent()
	parent.remove_child(mv)   # leaving the tree runs _exit_tree
	assert_float(EarthClock.current_progress()).is_equal(1.0)
	parent.add_child(mv)


func test_apply_earth_clock_pushes_the_tick_over_core_exposure() -> void:
	var rules: MatchRules = MatchRules.new()
	rules.tick_hz = 30
	rules.core_exposure_s = 1200.0
	MatchSun.apply_earth_clock(rules, 600 * rules.tick_hz)
	assert_float(EarthClock.current_progress()).is_equal(0.5)
	EarthClock.reset()


func test_reduced_motion_reaches_set_b_and_the_router() -> void:
	_dev.match_view.reduced_motion = true
	assert_bool(_dev.match_view.vfx_b.domes.reduced_motion).is_true()
	assert_bool(_dev.match_view.vfx_b.ease.reduced_motion).is_true()
	assert_bool(_dev.match_view.vfx_router.reactor_def >= 0).is_true()
	assert_object(_dev.match_view.entity_pool.wreck_ease).is_same(_dev.match_view.vfx_b.ease)


class GhostMockView extends SimView:
	var _ids: PackedInt32Array = PackedInt32Array()
	var _p: Dictionary = {}
	var _t: Dictionary = {}
	var hidden: Dictionary = {}
	var dead: Dictionary = {}

	func add(id: int, team_id: int, at: Vector3) -> void:
		var _a: bool = _ids.append(id)
		_p[id] = at
		_t[id] = team_id

	func visible_ids(_team: int) -> PackedInt32Array:
		var out: PackedInt32Array = PackedInt32Array()
		for id: int in _ids:
			if not hidden.has(id) and not dead.has(id):
				var _a: bool = out.append(id)
		return out

	func alive(id: int) -> bool:
		return not dead.has(id)

	func team(id: int) -> int:
		return _t.get(id, -1)

	func pos(id: int) -> Vector3:
		return _p.get(id, Vector3.ZERO)

	func def_id(_id: int) -> int:
		return 0


func test_tier_budget_is_applied_at_start_and_on_a_tier_change() -> void:
	var mv: MatchView = _dev.match_view
	assert_int(mv.vfx_b.puffs.live_cap()).is_equal(FrameBudget.puff_cap(mv.tier.raw))
	assert_int(mv.explosion_lights.cap).is_equal(roundi(Def.num(mv.tier.raw.get("explosion_lights", 0))))
	var low: QualityTierDef = _c.quality_tiers[0]
	_dev.quality.tier_changed.emit(low, &"downshift")
	assert_int(mv.vfx_b.puffs.live_cap()).is_equal(100)
	assert_int(mv.explosion_lights.cap).is_equal(0)
	assert_int(mv.vfx_pool.quad_cap).is_equal(roundi(Def.num(low.raw.get("particle_quads_cap", 0))))


func test_structure_lost_flashes_an_explosion_light() -> void:
	var mv: MatchView = _dev.match_view
	mv.explosion_lights.set_cap(2)
	var ev: SimEvent = SimEvent.new()
	ev.kind = SimEvent.Kind.STRUCTURE_LOST
	ev.a = _dev.controller.view().structures()[0]
	ev.pos = _core_dir() * Sphere.PLANET_RADIUS
	_inject(ev)
	assert_int(mv.explosion_lights.active_count()).is_equal(1)


# --- UX-70: the Roster panel, three open paths and a possess ----------------------------------------------------------

func test_roster_opens_from_the_roster_intent_and_toggles() -> void:
	_dev.on_key(DevMatch.KEY_ROSTER)
	assert_bool(_dev.ui_host.roster_panel.is_open).is_true()
	assert_int(_dev.ui_host.roster_panel.rows.size()).is_equal(2)   # the human and one bot
	_dev.on_key(DevMatch.KEY_ROSTER)
	assert_bool(_dev.ui_host.roster_panel.is_open).is_false()


func test_roster_opens_from_the_pause_players_item() -> void:
	var ps: PauseScreen = auto_free((load("res://scenes/ui/screens/pause.tscn") as PackedScene).instantiate()) as PauseScreen
	ps.configure(PauseModel.items(false, true, PauseModel.SCOPE_IN_PROCESS, false))
	add_child(ps)
	assert_bool(ps.button_of(&"players").disabled).is_false()
	var _c1: int = ps.item_chosen.connect(func(id: StringName) -> void: var _o: bool = _dev.ui_host.on_pause_item(id))
	ps.button_of(&"players").pressed.emit()
	assert_bool(_dev.ui_host.roster_panel.is_open).is_true()
	assert_bool(_dev.ui_host.on_pause_item(&"resume")).is_false()


func test_pause_screen_players_item_opens_the_roster_through_the_flow() -> void:
	var host: Control = auto_free(Control.new()) as Control
	add_child(host)
	var flow: ScreenFlow = auto_free(ScreenFlow.new()) as ScreenFlow
	add_child(flow)
	flow.setup(host)
	var boot: BootFlow = auto_free(BootFlow.new()) as BootFlow
	add_child(boot)
	boot.pause_host = _dev.ui_host
	ScreenRoutes.register_all(flow, boot)
	flow.register(ScreenId.MATCH, func() -> FlowScreen: return FlowScreen.new())
	assert_bool(flow.start(ScreenId.MATCH)).is_true()
	assert_bool(flow.go(ScreenId.PAUSE)).is_true()
	var pause: PauseScreen = (flow.current as ScreenHost).inner as PauseScreen
	pause.button_of(&"players").pressed.emit()
	assert_that(flow.current_id).is_equal(ScreenId.MATCH)
	assert_bool(_dev.ui_host.roster_panel.is_open).is_true()


func test_roster_opens_from_the_choosers_roster_choice_and_closing_falls_back_to_tactical() -> void:
	var id: int = _spawn_dart(0, 0, _core_dir(), 400.0)
	assert_int(_dev.controller.possess(id).code).is_equal(CommandResult.Code.ACCEPTED)
	_dev.controller.tick_once()
	_dev.rig.death_cam_done.emit(_dev.controller.view().pos(id))
	assert_bool(_dev.ui_host.chooser_view.chooser.choose(2)).is_true()
	assert_bool(_dev.ui_host.roster_panel.is_open).is_true()
	_dev.ui_host.roster_panel.close()
	assert_bool(_dev.rig.is_moving()).is_true()   # Tactical over the Core


func test_a_roster_pick_possesses_the_unit() -> void:
	var id: int = _spawn_dart(0, 0, _core_dir(), 400.0)
	assert_int(id).is_not_equal(0)
	_dev.ui_host.open_roster()
	_dev.ui_host.roster_panel.unit_picked.emit(id)
	_dev.controller.tick_once()
	assert_int(_dev.controller.possessed_id).is_equal(id)


func test_a_roster_pick_of_a_teammates_flown_unit_asks_for_a_hand_over() -> void:
	var id: int = _spawn_dart(0, 3, _core_dir(), 400.0)
	assert_int(id).is_not_equal(0)
	_dev.controller.world().add_player(3, 0, &"", PlayerTable.KIND_HUMAN)
	assert_int(_dev.controller.world().apply_command(Command.possess(3, id)).code).is_equal(CommandResult.Code.ACCEPTED)
	_dev.controller.tick_once()
	var toasts: Array[String] = []
	_dev.ui_host.toast.connect(func(t: String) -> void: toasts.append(t))
	_dev.ui_host.open_roster()
	_dev.ui_host.roster_panel.unit_picked.emit(id)
	assert_array(toasts).contains([tr(&"ui.roster.handover_asked")])
	assert_int(_dev.controller.view().possessor(id)).is_equal(3)      # theirs until they let go


func test_the_pip_pin_takes_an_entitys_place_and_clears() -> void:
	var id: int = _spawn_dart(0, 0, _core_dir(), 400.0)
	_dev.ui_host.pin_pip(id)
	assert_int(_dev.ui_host.pip_cam.target).is_equal(PipCamera.Target.PINNED)
	_dev.ui_host.pin_pip(0)
	assert_int(_dev.ui_host.pip_cam.target).is_not_equal(PipCamera.Target.PINNED)
