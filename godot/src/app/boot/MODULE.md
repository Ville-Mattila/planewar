# app/boot - MODULE.md

Contract for the APP-01 boot sequence (01 s8.2, 03 s13, 06 s8 / s9.1): a nested contract so `app/MODULE.md` stays <= 300 lines.
A change to "Public API" or "Invariants" is a contract change: contract tests first, same PR; `tools/gen_module_api.py --check` must pass.

| Field | Value |
|---|---|
| Responsibility | `boot.tscn` -> BootFlow (defs, quality manager, settings, pre-warm window + benchmark) -> start gate / age prompt / main menu; routes the UX-25 static screens and the settings screen on `ScreenFlow`. |
| Lane owner tier | Sonnet |
| May depend on | everything below `app` |
| Status | APP-01 implemented |

## Public API

```gdscript
# owns: godot/src/app/boot_flow.gd godot/src/app/boot_root.gd godot/src/app/boot_launcher.gd godot/src/app/boot_route.gd godot/src/app/boot_prefs.gd godot/src/app/age_band.gd godot/src/app/boot_screen.gd godot/src/app/start_gate_screen.gd godot/src/app/age_gate_screen.gd godot/src/app/screen_host.gd godot/src/app/screen_routes.gd
class_name BootFlow extends Node           # APP-01: the boot coroutine (01 s8.2, 06 s8 Boot states)
signal progress(state: StringName, fraction: float); signal finished(next: StringName, args: Dictionary); signal failed(state: StringName); signal remap_requested; signal pause_item(id: StringName)
const LOADING_CORE: StringName; const LOADING_MAP_PACK: StringName; const PREWARM: StringName; const ERROR_NO_WEBGL2: StringName; const WARN_STORAGE: StringName
const MENU_MARKER: String                  # "planewar: main_menu ready": the web smoke --ready-marker line
var prefs: BootPrefs; var probe: QualityProbe; var quality: QualityManager; var benchmark_enabled: bool; var prewarmed: int; var prewarm_ids: PackedStringArray
var pause_host: MatchUiHost; var match_online: bool; var storage_warning: bool; var user_activated_override: int   # -1 detect (test seam: 0 / 1 force)
func run(window: Node) -> void              # prefs -> defs (ContentDB.load_all_async) -> quality manager -> pre-warm + benchmark -> `finished(next, args)`
var settings: SettingsModel; var settings_path: String   # loaded + bound to `quality` at boot, `SettingsApplier.apply` on every write; signal remap_requested
func first_run() -> bool; func args_for(id: StringName) -> Dictionary; func menu_args() -> Dictionary; func diagnose_content(root: String = ContentDB.DEFS_ROOT) -> PackedStringArray
class_name BootLauncher extends Node       # the only script on boot.tscn; loads BootRoot at run time (autoloads do not compile under validate_scenes -s); var root: Node
class_name BootRoot extends Node           # ScreenFlow + BootFlow on a CanvasLayer; logs MENU_MARKER (web) on MAIN_MENU
signal main_menu_shown(ms_since_start: int);  var flow: ScreenFlow; var boot: BootFlow; var marker_sink: Callable; var auto_run: bool; var match_flow: MatchFlow; var crash: CrashReporter   # NET-41 (app/crash/MODULE.md)
class_name BootRoute extends RefCounted    # pure hand-off rules
static func after_boot(web: bool, user_activated: bool, first_run: bool) -> StringName; static func after_start_gate(first_run: bool) -> StringName
static func after_age(mission_id: StringName) -> StringName; static func mission_one(dir: String = CAMPAIGN_DIR) -> StringName; static func mission_args(mission_id: StringName) -> Dictionary
class_name BootPrefs extends RefCounted    # first-run flag, age band, quality keys in user://settings.cfg through Saves
var path: String; var storage_ok: bool;  func load_file() -> bool; func is_first_run() -> bool; func age_band() -> StringName; func complete_intro(band: StringName) -> Error; func quality_prefs() -> Dictionary; func set_quality_prefs(prefs: Dictionary) -> Error; func save_file() -> Error
class_name AgeBand extends RefCounted      # 06 s9.5: only the band is stored; year-only entry rounds to the younger band
enum Band { UNDER_13, AGE_13_15, AGE_16_17, ADULT }
static func band_for(year: int, now_year: int) -> Band; static func name_of(band: Band) -> StringName; static func parse_year(text: String, now_year: int) -> int; static func valid_year(year: int, now_year: int) -> bool
class_name BootScreen extends FlowScreen
func show_state(p_state: StringName, fraction: float) -> void; func status_text() -> String; func banner_text() -> String
class_name StartGateScreen extends FlowScreen
signal started
func initial_focus() -> Control
class_name AgeGateScreen extends FlowScreen   # enum State { ENTRY, CONFIRM }
signal confirmed(band: StringName, locale_code: String)
var state: State; var band: AgeBand.Band; var now_year: int; var settings_path: String
func set_year_text(text: String) -> void; func confirm() -> bool; func choose_language(code: StringName) -> Error
func initial_focus() -> Control; func language_button(code: StringName) -> Button; func year_field() -> LineEdit; func confirm_button() -> Button
class_name ScreenHost extends FlowScreen      # hosts a ui ScreenBase (ui cannot name FlowScreen, D1); var inner: ScreenBase
static func make(scene: PackedScene) -> ScreenHost;  func pop_via(flow: ScreenFlow) -> bool
func enter(args: Dictionary) -> void; func exit() -> void; func handle_back() -> bool; func initial_focus() -> Control
class_name ScreenRoutes extends RefCounted    # UX-25's six static screens + boot / gates registered on a ScreenFlow
static func register_all(flow: ScreenFlow, boot: BootFlow) -> void; static func args_for(id: StringName, boot: BootFlow) -> Dictionary; static func wire(flow: ScreenFlow, boot: BootFlow, id: StringName) -> void
static func start_skirmish(flow: ScreenFlow, screen: SetupScreen, players: int) -> bool
static func wire_settings(flow: ScreenFlow, boot: BootFlow, inner: Control) -> void; static func watch_replay(flow: ScreenFlow, screen: ReplaysScreen, index: int) -> bool; static func wire_pause(flow: ScreenFlow, boot: BootFlow, inner: Control) -> void; static func on_pause_item(flow: ScreenFlow, boot: BootFlow, item: StringName) -> bool; static func on_menu_item(flow: ScreenFlow, boot: BootFlow, item: StringName) -> bool; static func on_age_confirmed(flow: ScreenFlow, boot: BootFlow, band: StringName) -> bool
```

## Invariants

- B1 (APP-01): boot order is prefs -> WebGL2 check (web with no adapter = ERROR_NO_WEBGL2) -> `ContentDB.load_all_async` -> `QualityManager` (selected from the stored prefs, published on `App`) -> pre-warm window (every `VfxPrewarm.load_list()` effect spawned once, then the 2 s benchmark only while `needs_benchmark()`, verdict persisted) -> hand-off by `BootRoute`: web without `navigator.userActivation.hasBeenActive` -> START_GATE; first run -> AGE_GATE; else MAIN_MENU. After the age prompt: LOADING with Mission 1 (`content/campaign/m01_*.json`) when one exists, else MAIN_MENU (`AGE_GATE -> MAIN_MENU` is an APP-01 edge). Storage blocked = WARN_STORAGE banner and no first run (nothing could remember the age answer; the empty band is the most restricted for UX-35). Entering MAIN_MENU on web logs `BootFlow.MENU_MARKER` once.
- B2: boot builds `SettingsModel` (load_file, bind(quality, null), `SettingsApplier.apply(snapshot())`); `apply_prefs` runs at bind and only when `quality_tier` changes (S4), so a downshift survives other saves.   B3: `ScreenHost.handle_back` is false while the host pops (`pop_via`), so a ui screen's own `handle_back -> back_requested` pops exactly once.
- B4: while `App.offline_match` is set, PAUSE, SETTINGS and SAVE_LOAD keep the match's `Engine.time_scale`; entering MATCH re-applies `game_speed` (a pause-Settings change takes effect on return); any other screen resets to 1.0 and clears the flag.

## Test entry points

- `godot/test/unit/app/test_boot_flow.gd`, `test_boot_root.gd`, `test_boot_route.gd`, `test_boot_prefs.gd`, `test_age_band.gd`, `test_age_gate_screen.gd`, `test_screen_routes.gd` (APP-01: states, pre-warm count, benchmark once, settings hook, start gate, WebGL2 / storage, marker, six screens + args, age prompt)

## Open items

- APP-01: settings / lobby / loading / match screens register in `ScreenRoutes` from their tasks (UX-28, UX-69); Boot progress inside LOADING_CORE is coarse (0 / 1): per-file progress needs a `ContentDB` signal (needs content). UX-35 owns the month question and under-13 locks of the age prompt.
