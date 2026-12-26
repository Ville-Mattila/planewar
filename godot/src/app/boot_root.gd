class_name BootRoot extends Node
## Script of `scenes/app/boot.tscn` (the project's main scene): hosts `ScreenFlow` on a CanvasLayer, shows the boot
## screen at once, runs `BootFlow` and hands off to its screen. On web, entering the main menu logs one console marker
## line (`BootFlow.MENU_MARKER`) which `tools/web_smoke.py --ready-marker` waits for (TA-70 remainder).

signal main_menu_shown(ms_since_start: int)

## Screens opened from the pause menu keep the match's speed (B4).
const SCREEN_LAYER: int = 10   ## above the match HUD
const PERF_SCENE: String = "res://scenes/presentation/perf/perf_overlay.tscn"
const PAUSE_SCREENS: Array[StringName] = [ScreenId.PAUSE, ScreenId.SETTINGS, ScreenId.SAVE_LOAD]

var flow: ScreenFlow = null
var boot: BootFlow = null
var marker_sink: Callable = Callable()   ## test seam: Callable(line: String); default is the web console
var auto_run: bool = true
var match_flow: MatchFlow = null         ## APP-04: runs the match behind the LOADING / MATCH / PAUSE / RESULTS screens
var crash: CrashReporter = null   ## NET-41: null when `auto_run` is off (tests set their own)

var _layer: CanvasLayer = null
var _host: Control = null


func _ready() -> void:
	if auto_run:
		crash = CrashReporter.new()
		App.add_child(crash)   # outlives scene changes; leaving the tree is the clean exit
		crash.start_default()
		crash.send_early()
	_layer = CanvasLayer.new()
	_layer.layer = SCREEN_LAYER
	add_child(_layer)
	_host = Control.new()
	_host.set_anchors_preset(Control.PRESET_FULL_RECT)
	_host.mouse_filter = Control.MOUSE_FILTER_IGNORE   # the match HUD lives on a lower layer
	_layer.add_child(_host)
	flow = ScreenFlow.new()
	add_child(flow)
	flow.setup(_host)
	boot = BootFlow.new()
	add_child(boot)
	ScreenRoutes.register_all(flow, boot)
	boot.perf = (load(PERF_SCENE) as PackedScene).instantiate() as PerfOverlay   # TA-32: every build type, F3
	add_child(boot.perf)
	match_flow = MatchFlow.new()
	add_child(match_flow)
	match_flow.setup(flow, boot)
	ScreenKit.on(flow.screen_changed, _on_screen_changed)
	ScreenKit.on(flow.quit_requested, func() -> void: get_tree().quit())
	ScreenKit.on(boot.progress, _on_progress)
	ScreenKit.on(boot.finished, _on_finished)
	var _s: bool = flow.start(ScreenId.BOOT)
	if auto_run:
		await boot.run(self)


func _on_progress(state: StringName, fraction: float) -> void:
	Log.info(&"boot", "%s %.1f at %d ms" % [state, fraction, Time.get_ticks_msec()])
	if state == BootFlow.PREWARM and fraction == 0.0 and crash != null:   # settings are loaded: the earliest send
		crash.set_content_hash(ContentDB.content_hash_hex())
		crash.send_pending(_crash_consent())
		ScreenKit.on(boot.settings.changed, func(key: StringName) -> void:
			if key == CrashReporter.SETTING:
				crash.remember_consent(_crash_consent()))
	var screen: BootScreen = flow.current as BootScreen
	if screen != null:
		screen.show_state(state, fraction)


func _crash_consent() -> bool:
	return CrashReporter.allowed(boot.settings.get_bool(CrashReporter.SETTING), boot.prefs.age_band())


func _on_finished(next: StringName, args: Dictionary) -> void:
	if Config.get_flag(SmokeRun.FLAG):
		var _m: bool = flow.start(ScreenId.MAIN_MENU, boot.menu_args())
		var smoke: SmokeRun = SmokeRun.new()
		add_child(smoke)
		smoke.begin(match_flow)
		return
	var ok: bool = flow.go(next, args)
	Log.info(&"boot", "hand-off to %s: %s" % [next, "shown" if ok else "refused"])


func _on_screen_changed(id: StringName, _args: Dictionary) -> void:
	if crash != null:
		crash.set_kind(&"menu" if id != ScreenId.MATCH else (&"offline" if App.offline_match else &"online"))
	if id == ScreenId.MATCH and App.offline_match and App.settings != null:
		SettingsApplier.apply_game_speed(App.settings.snapshot(), true)   # back from pause Settings: the new speed
	elif not (App.offline_match and PAUSE_SCREENS.has(id)) and id != ScreenId.MATCH:   # menus, loading, online: full speed
		App.offline_match = false
		SettingsApplier.apply_game_speed({}, false)
	if id != ScreenId.MAIN_MENU:
		return
	var ms: int = Time.get_ticks_msec()
	Log.info(&"boot", "main menu after %d ms" % ms)
	if marker_sink.is_valid():
		marker_sink.call(BootFlow.MENU_MARKER)
	else:
		WebBridge.console_log(BootFlow.MENU_MARKER)
	main_menu_shown.emit(ms)
