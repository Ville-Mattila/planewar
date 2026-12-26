class_name BootFlow extends Node
## Boot sequence (01 s8.2, 03 s13, 06 s8 / s9.1): core defs via `ContentDB.load_all_async`, the pre-warm window (every
## `vfx_prewarm.json` effect spawned once, plus the TA-31 2 s benchmark while no verdict is stored), then the hand-off
## screen from `BootRoute`. States are the boot screen's (06 s8 table): LOADING_CORE, LOADING_MAP_PACK, PREWARM,
## ERROR_NO_WEBGL2, WARN_STORAGE. `run` is a coroutine; headless tests drive it with `benchmark_enabled = false`.

signal progress(state: StringName, fraction: float)   ## fraction 0..1 within the state
signal finished(next: StringName, args: Dictionary)   ## the screen to show after Boot, with its enter args
signal remap_requested                                 ## the settings screen's Remap button; the BindingStore owner opens the remap screen
signal pause_item(id: StringName)                        ## UX-70: a pause menu item nobody else handled (Save, Load, Chat, Surrender)
signal failed(state: StringName)                       ## ERROR_NO_WEBGL2, or LOADING_CORE when the defs did not load

const LOADING_CORE: StringName = &"loading_core"
const LOADING_MAP_PACK: StringName = &"loading_map_pack"
const PREWARM: StringName = &"prewarm"
const ERROR_NO_WEBGL2: StringName = &"error_no_webgl2"
const WARN_STORAGE: StringName = &"warn_storage"
const MENU_MARKER: String = "planewar: main_menu ready"   ## the web smoke test's --ready-marker line
const SETTLE_FRAMES: int = 2                                ## frames the pre-warmed effects stay drawn
const PREWARM_AT: Vector3 = Vector3(0.0, 0.0, -5.0)         ## in front of the pre-warm camera

var prefs: BootPrefs = BootPrefs.new()
var probe: QualityProbe = null
var quality: QualityManager = null
var settings: SettingsModel = null      ## UX-28 source of truth: loaded, bound to `quality` and applied at boot
var settings_path: String = ""         ## test seam; empty = the SettingsStore default
var benchmark_enabled: bool = true
var prewarmed: int = 0                  ## effects spawned in the pre-warm window
var prewarm_ids: PackedStringArray = PackedStringArray()
var storage_warning: bool = false
var perf: PerfOverlay = null         ## TA-32: the performance overlay BootRoot mounts (F3, pause menu)
var pause_host: MatchUiHost = null     ## UX-70: the running match's UI host; the pause menu's Players item opens its Roster
var match_online: bool = false          ## APP-04: the running match is online (pause items)
var match_replay: bool = false          ## UX-42: the running match is a replay (no Save / Load)
var user_activated_override: int = -1   ## test seam: -1 detect, 0 / 1 force the web start-gate fact


func run(window: Node) -> void:
	if probe == null:
		probe = QualityProbe.detect()
	storage_warning = not prefs.load_file()
	if storage_warning:
		progress.emit(WARN_STORAGE, 1.0)
	if probe.is_web and probe.adapter_name.is_empty():
		progress.emit(ERROR_NO_WEBGL2, 1.0)
		failed.emit(ERROR_NO_WEBGL2)
		return
	progress.emit(LOADING_CORE, 0.0)
	await ContentDB.load_all_async()
	if not ContentDB.is_loaded():
		var _bad: PackedStringArray = diagnose_content()
		failed.emit(LOADING_CORE)
		return
	progress.emit(LOADING_CORE, 1.0)
	progress.emit(LOADING_MAP_PACK, 0.0)
	await get_tree().process_frame
	progress.emit(LOADING_MAP_PACK, 1.0)
	_make_quality(window)
	progress.emit(PREWARM, 0.0)
	await _prewarm(window)
	progress.emit(PREWARM, 1.0)
	var next: StringName = BootRoute.after_boot(probe.is_web, _user_activated(), first_run())
	finished.emit(next, args_for(next))


## A first run needs storage to remember the answer: with it blocked (web private mode) the age prompt is not shown on
## every launch; the stored band stays empty, which UX-35 treats as the most restricted band (chat and analytics off).
func first_run() -> bool:
	return prefs.storage_ok and prefs.is_first_run()


## Enter args of the screens boot hands off to (what the host reads, 06 s8 / ui screens).
func args_for(id: StringName) -> Dictionary:
	match id:
		ScreenId.MAIN_MENU:
			return menu_args()
		ScreenId.AGE_GATE:
			return {"locale": TranslationServer.get_locale()}
	return {}


func menu_args() -> Dictionary:
	var next: String = MatchSaves.newest_loadable(ContentDB.content_set())
	return {
		"continue_note": String(MatchSaves.OLDER_COPY) if MatchSaves.older_copy(next) else "",
		"signed_in": false, "reachable": true, "continue_available": not next.is_empty(), "saves_available": MatchSaves.any(), "update_required": false,
		"native": not probe.is_web, "version": str(ProjectSettings.get_setting("application/config/version", "")),
		"content_hash": ContentDB.content_hash_hex().left(8), "git_sha": "",
	}


## Logs every def file that does not parse (name, size, first bytes) so a failed load names its cause in the console.
func diagnose_content(root: String = ContentDB.DEFS_ROOT) -> PackedStringArray:
	var bad: PackedStringArray = PackedStringArray()
	for f: String in DirAccess.get_files_at(root):
		if not f.ends_with(".json"):
			continue
		var text: String = FileAccess.get_file_as_string(root.path_join(f))
		var parsed: Variant = JSON.parse_string(ContentHash.strip_bom(text))
		if parsed == null or ContentHash.canonical(parsed).is_empty():
			var _a: bool = bad.push_back(f)
			Log.error(&"boot", "def file %s does not parse or holds an unsupported number (%d bytes, starts %s)" % [f, text.length(), text.left(24).c_escape()])
	Log.error(&"boot", "content load failed; %d def file(s) checked in %s, %d bad" % [DirAccess.get_files_at(root).size(), root, bad.size()])
	return bad


func _make_quality(window: Node) -> void:
	quality = QualityManager.new()
	add_child(quality)
	var _e: Error = quality.setup(ContentDB.quality_tiers, probe, window.get_viewport(), ContentDB.quality_benchmark)
	quality.apply_prefs(prefs.quality_prefs())   # the stored benchmark verdict (`quality_auto_tier`)
	settings = SettingsModel.new(settings_path)
	var _l: Error = settings.load_file()
	settings.bind(quality, null)   # quality_tier -> apply_prefs now and only when that setting changes (TA-31)
	SettingsApplier.apply(settings.snapshot(), window.get_window(), quality, App.offline_match)
	var _c: int = settings.changed.connect(_on_setting_changed.bind(window))
	var _t: int = quality.tier_changed.connect(_on_tier_changed)
	App.quality = quality
	App.prefs = prefs
	App.settings = settings


## The pre-warm window (06 s9.1): one of every `vfx_prewarm.json` effect drawn in front of a camera for a few frames,
## then the benchmark (2 s) when no verdict is stored.
func _prewarm(window: Node) -> void:
	var root: Node3D = Node3D.new()
	var cam: Camera3D = Camera3D.new()
	root.add_child(cam)
	var pool: VfxPool = VfxPool.new()
	root.add_child(pool)
	window.add_child(root)
	cam.current = true
	prewarm_ids = VfxPrewarm.load_list()
	pool.setup(maxi(prewarm_ids.size(), 1))
	prewarmed = VfxPrewarm.run(pool, prewarm_ids, PREWARM_AT)
	for i: int in SETTLE_FRAMES:
		await get_tree().process_frame
	VfxPrewarm.finish(pool)
	if benchmark_enabled and quality.needs_benchmark():
		var bench: QualityBenchmark = quality.start_benchmark(window)
		await bench.finished
		var _e: Error = prefs.set_quality_prefs(quality.to_prefs())
		bench.queue_free()
	root.queue_free()


## Text scale, audio, fps cap and game speed follow every settings write; the tier is the model's own hook.
func _on_setting_changed(_key: StringName, window: Node) -> void:
	SettingsApplier.apply(settings.snapshot(), window.get_window(), quality, App.offline_match)


## A tier change (downshift, setting, benchmark) resets `Engine.max_fps` to the tier's cap; the user's cap is re-applied.
func _on_tier_changed(_tier: QualityTierDef, _why: StringName) -> void:
	SettingsApplier.apply_fps(settings.snapshot(), quality)


func _user_activated() -> bool:
	if user_activated_override >= 0:
		return user_activated_override == 1
	if not probe.is_web:
		return true
	var v: Variant = WebBridge.eval("navigator.userActivation ? navigator.userActivation.hasBeenActive : true")
	Log.info(&"boot", "user activation answer: %s (type %d)" % [str(v), typeof(v)])
	# JavaScriptBridge hands a JS boolean back as a bool or as a number depending on the build
	return (v is bool and v == true) or ((v is float or v is int) and Def.num(v) != 0.0)
