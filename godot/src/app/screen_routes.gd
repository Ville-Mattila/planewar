class_name ScreenRoutes extends RefCounted
## Registers the screens `ScreenFlow` shows and wires their signals to flow moves (06 s8). UX-25's six static screens
## (main_menu, setup_skirmish, campaign, briefing, replays, about) are ui scenes hosted by `ScreenHost`; boot, the web
## start gate and the age prompt are app screens; MATCH is `MatchFlow`'s. Later screens (lobby) register the same
## way from their own tasks. `ctx` supplies the menu footer args and the version string.

const SCENE_DIR: String = "res://scenes/ui/screens/"
const STATIC_SCENES: Dictionary[StringName, String] = {
	ScreenId.MAIN_MENU: "main_menu.tscn", ScreenId.SETUP_SKIRMISH: "setup_skirmish.tscn",
	ScreenId.CAMPAIGN: "campaign.tscn", ScreenId.BRIEFING: "briefing.tscn",
	ScreenId.REPLAYS: "replays.tscn", ScreenId.ABOUT: "about.tscn", ScreenId.SETTINGS: "settings.tscn",
	ScreenId.PAUSE: "pause.tscn", ScreenId.LOADING: "loading.tscn", ScreenId.RESULTS: "results.tscn",
	ScreenId.RECONNECTING: "reconnecting.tscn", ScreenId.SAVE_LOAD: "save_load.tscn",
}
## Main menu item id (MenuModel) -> screen it opens; items with no screen yet (online, quit...) are not listed.
const MENU_TARGETS: Dictionary[StringName, StringName] = {
	MenuModel.SKIRMISH: ScreenId.SETUP_SKIRMISH, MenuModel.COOP: ScreenId.SETUP_COOP,
	MenuModel.CAMPAIGN: ScreenId.CAMPAIGN, MenuModel.REPLAYS: ScreenId.REPLAYS,
	MenuModel.SETTINGS: ScreenId.SETTINGS, MenuModel.PROFILE: ScreenId.PROFILE,
	MenuModel.ONLINE: ScreenId.ONLINE, MenuModel.ABOUT: ScreenId.ABOUT, MenuModel.LOAD: ScreenId.SAVE_LOAD,
}


## Registers every screen this lane can show and connects the flow's `screen_changed` to the wiring below.
static func register_all(flow: ScreenFlow, boot: BootFlow) -> void:
	flow.register(ScreenId.BOOT, func() -> FlowScreen: return BootScreen.new())
	flow.register(ScreenId.START_GATE, func() -> FlowScreen: return StartGateScreen.new())
	flow.register(ScreenId.AGE_GATE, func() -> FlowScreen: return AgeGateScreen.new())
	for id: StringName in STATIC_SCENES:
		var scene: PackedScene = load(SCENE_DIR + STATIC_SCENES[id]) as PackedScene
		flow.register(id, func() -> FlowScreen: return ScreenHost.make(scene))
	ScreenKit.on(flow.screen_changed, func(id: StringName, _args: Dictionary) -> void: wire(flow, boot, id))


## Enter args for a screen opened from a menu or the campaign map (boot passes the main menu's own).
static func args_for(id: StringName, boot: BootFlow) -> Dictionary:
	match id:
		ScreenId.MAIN_MENU:
			return boot.menu_args()
		ScreenId.SETUP_SKIRMISH:
			var caps: CapsDef = ContentDB.caps(Config.default_offline_caps_profile())
			var lite: bool = Config.default_offline_caps_profile() == &"lite"
			return {"caps": {"slots": caps.slots, "units": caps.units, "structures": caps.structures,
				"projectiles": caps.projectiles, "wrecks": caps.wrecks}, "lite": lite, "maps": Array(SkirmishSetup.maps()),
				"difficulties": Array(SkirmishSetup.difficulties(ContentDB.content_set())),
				"difficulty": StaticParams.text("default_difficulty")}
		ScreenId.CAMPAIGN:
			return MissionEntry.campaign_args(StaticParams.id_list("mission_ids"))
		ScreenId.SAVE_LOAD:   # UX-42: the main menu's Load game; Pause passes its own
			return SaveMenu.args(SaveMenu.LOAD, ContentDB.content_set(), false)
		ScreenId.REPLAYS:
			return {"entries": [], "protocol_version": Protocol.PROTOCOL_VERSION, "content_hash": ContentDB.content_hash_hex()}
		ScreenId.ABOUT:
			return {"version": str(boot.menu_args().get("version", ""))}
		ScreenId.SETTINGS:
			if boot.settings != null:   # NET-41: no crash reports without an age of 13 or more, and the switch says why
				var band: StringName = boot.prefs.age_band()
				var why: StringName = &"ui.settings.locked_age_unknown" if band.is_empty() else &"ui.settings.locked_age"
				boot.settings.set_blocked(CrashReporter.SETTING, &"" if CrashReporter.allowed(true, band) else why)
			return {"store": boot.settings, "signed_in": boot.settings != null and boot.settings.signed_in,
				"version": str(boot.menu_args().get("version", ""))}
	return {}


## Connects the signals of the screen just shown. Every show builds a fresh instance, so nothing connects twice.
static func wire(flow: ScreenFlow, boot: BootFlow, id: StringName) -> void:
	var inner: Control = flow.current
	var host: ScreenHost = inner as ScreenHost
	if host != null:
		inner = host.inner
	if inner == null:
		return
	var back: Callable = func() -> void:
		var _b: bool = host.pop_via(flow) if host != null else flow.back()
	if inner.has_signal(&"back_requested"):
		ScreenKit.on(Signal(inner, &"back_requested"), back)
	match id:
		ScreenId.START_GATE:
			ScreenKit.on(Signal(inner, &"started"), func() -> void: var _g: bool = flow.go(BootRoute.after_start_gate(boot.first_run())))
		ScreenId.AGE_GATE:
			ScreenKit.on(Signal(inner, &"confirmed"), func(band: StringName, _code: String) -> void: var _a: bool = on_age_confirmed(flow, boot, band))
		ScreenId.MAIN_MENU:
			ScreenKit.on(Signal(inner, &"item_chosen"), func(item: StringName) -> void: var _m: bool = on_menu_item(flow, boot, item))
		ScreenId.SETTINGS:
			wire_settings(flow, boot, inner)
		ScreenId.PAUSE:
			wire_pause(flow, boot, inner)
		ScreenId.SAVE_LOAD:
			if boot.pause_host == null and inner is SaveLoadScreen:   # from the main menu; over a match `MatchFlow` wires it
				SaveMenu.wire(flow, inner as SaveLoadScreen, null, ContentDB.content_set(), false)
		ScreenId.SETUP_SKIRMISH:
			ScreenKit.on(Signal(inner, &"start_requested"), func(players: int) -> void: var _s: bool = start_skirmish(flow, inner as SetupScreen, players))
		ScreenId.RESULTS:
			ScreenKit.on(Signal(inner, &"menu_requested"), func() -> void: var _r: bool = flow.go(ScreenId.MAIN_MENU, args_for(ScreenId.MAIN_MENU, boot)))
		ScreenId.CAMPAIGN:
			ScreenKit.on(Signal(inner, &"mission_chosen"), func(m: StringName) -> void: var _c: bool = flow.go(ScreenId.BRIEFING, MissionEntry.briefing_args(m)))
		ScreenId.REPLAYS:
			ScreenKit.on(Signal(inner, &"replay_chosen"), func(index: int) -> void: var _v: bool = watch_replay(flow, inner as ReplaysScreen, index))
		ScreenId.BRIEFING:
			ScreenKit.on(Signal(inner, &"launch_requested"), func(m: StringName) -> void: var _l: bool = flow.go(ScreenId.LOADING,
					{"mission": String(m), "mode": "campaign", "assists": Array((inner as BriefingScreen).assists_on)}))


## The five signals of the settings screen: remap (the host owns the BindingStore: `BootFlow.remap_requested`), sign-in
## and delete-account (the Account / Profile screens), sign-out (the model drops its sync).
static func wire_settings(flow: ScreenFlow, boot: BootFlow, inner: Control) -> void:
	ScreenKit.on(Signal(inner, &"remap_requested"), func() -> void: boot.remap_requested.emit())
	ScreenKit.on(Signal(inner, &"sign_in_requested"), func() -> void: var _a: bool = flow.go(ScreenId.ACCOUNT))
	ScreenKit.on(Signal(inner, &"delete_account_requested"), func() -> void: var _p: bool = flow.go(ScreenId.PROFILE))
	ScreenKit.on(Signal(inner, &"sign_out_requested"), func() -> void: boot.settings.set_signed_in(false))


## The setup screen's Start (APP-04): map and difficulty are the screen's, the seed is the clock's.
static func start_skirmish(flow: ScreenFlow, screen: SetupScreen, players: int) -> bool:
	var setup: MatchSetup = SkirmishSetup.build(ContentDB.content_set(), players, screen.map_id, screen.difficulty,
			Time.get_ticks_usec(), Config.default_offline_caps_profile())
	return MatchFlow.launch(flow, MatchRequest.skirmish(setup))


## UX-42: the replay viewer is the match screen over the chosen `.pwr`; an entry carries its `path` (NET-42 lists them).
static func watch_replay(flow: ScreenFlow, screen: ReplaysScreen, index: int) -> bool:
	var path: String = screen.entry_path(index)
	return not path.is_empty() and MatchFlow.launch(flow, MatchRequest.replay(path))


## UX-70 (06 s8 Pause): the pause items, offline or online (`boot.match_online`). Resume pops to the match; Players
## pops and opens the Roster over the match through `boot.pause_host`; Settings and Leave follow the flow edges.
static func wire_pause(flow: ScreenFlow, boot: BootFlow, inner: Control) -> void:
	if inner.has_method(&"configure"):
		var items: Array[PauseItem] = PauseModel.items(boot.match_online, not boot.match_replay, PauseModel.SCOPE_IN_PROCESS, false)
		for it: PauseItem in items:
			if it.id == &"load" and it.enabled and not MatchSaves.any():
				it.enabled = false
				it.reason_key = &"ui.pause.reason.no_save_yet"
		inner.call(&"configure", items)
	ScreenKit.on(Signal(inner, &"item_chosen"), func(item: StringName) -> void: var _p: bool = on_pause_item(flow, boot, item))


static func on_pause_item(flow: ScreenFlow, boot: BootFlow, item: StringName) -> bool:
	match item:
		&"resume":
			return _pop(flow)
		&"players":
			var ok: bool = _pop(flow)
			if boot.pause_host != null:
				ok = boot.pause_host.on_pause_item(item) and ok
			return ok
		&"settings":
			return flow.go(ScreenId.SETTINGS, args_for(ScreenId.SETTINGS, boot))
		&"leave":
			return flow.go(ScreenId.MAIN_MENU, args_for(ScreenId.MAIN_MENU, boot))
		&"save", &"load":
			return flow.go(ScreenId.SAVE_LOAD, SaveMenu.args(String(item), ContentDB.content_set()))
	boot.pause_item.emit(item)
	return false


## The pop of a Pause item: `pop_via` so the pause screen's own handle_back (B = Resume) is not asked again.
static func _pop(flow: ScreenFlow) -> bool:
	var host: ScreenHost = flow.current as ScreenHost
	return host.pop_via(flow) if host != null else flow.back()


static func on_menu_item(flow: ScreenFlow, boot: BootFlow, item: StringName) -> bool:
	if item == MenuModel.QUIT:
		flow.quit_requested.emit()
		return true
	if item == MenuModel.CONTINUE:
		return MatchFlow.launch(flow, MatchRequest.saved(MatchSaves.newest_loadable(ContentDB.content_set())))
	if not MENU_TARGETS.has(item):
		return false
	var target: StringName = MENU_TARGETS[item]
	return flow.go(target, args_for(target, boot))


## Stores the band, then Mission 1 when authored, else the main menu.
static func on_age_confirmed(flow: ScreenFlow, boot: BootFlow, band: StringName) -> bool:
	var _e: Error = boot.prefs.complete_intro(band)
	var mission: StringName = BootRoute.mission_one()
	var next: StringName = BootRoute.after_age(mission)
	return flow.go(next, BootRoute.mission_args(mission) if next == ScreenId.LOADING else args_for(next, boot))
