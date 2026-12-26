# app/match - MODULE.md

Contract for the APP-04 match entry: a nested contract so `app/MODULE.md` stays <= 300 lines. A change to "Public API" or
"Invariants" is a contract change: contract tests first, same PR; `tools/gen_module_api.py --check` must pass.

| Field | Value |
|---|---|
| Responsibility | Starting, running and ending a match behind the screens: Skirmish setup, saved games, online, missions. One entry: `MatchFlow.launch`. |
| Lane owner tier | Sonnet (Opus review) |
| May depend on | everything below `app` (`tools/deps.json`) |
| Must never touch | sim internals; keys or tokens in logs; `dev_match*` (excluded from every export) |
| Status | APP-04 and APP-03 implemented |

## How to start a match (UX-26 lobby, APP-03 missions)

`MatchFlow.launch(flow, request)` from any screen with a LOADING edge (main menu, skirmish setup, lobby, briefing, pause).
Online: `MatchRequest.online(transport, slot, token, connectors)`. A mission: `MissionEntry.request` (`app/mission/`), or
LOADING entered with `{mission, assists, first_run}`; a save that carries a mission block loads as one. Add no second
path: loading, warm-up, pause, results and teardown are all here.

## Public API

```gdscript
# owns: godot/src/app/match_request.gd godot/src/app/match_host.gd godot/src/app/match_flow.gd godot/src/app/match_screen.gd godot/src/app/match_results.gd godot/src/app/match_saves.gd godot/src/app/skirmish_setup.gd godot/src/app/smoke_run.gd
class_name MatchRequest extends RefCounted        # one match from any source
enum Source { NEW, SAVED, ONLINE }
var source: Source; var setup: MatchSetup; var save_path: String; var transport: Transport; var connectors: Array[Callable]
var slot: int; var join_token: PackedByteArray; var debug_commands: bool; var mission: MissionSession
var prepare: Callable                             # Callable(MatchController) -> Result, after start / load / join, before the view
static func skirmish(p_setup: MatchSetup) -> MatchRequest;  static func saved(path: String) -> MatchRequest
static func online(p_transport: Transport, p_slot: int, token: PackedByteArray, p_connectors: Array[Callable] = []) -> MatchRequest
func map_id() -> StringName                       # &"" online or for an unreadable save
func make_controller() -> MatchController;  func open(controller: MatchController, content: ContentSet) -> Result
class_name MatchFlow extends Node                 # BootRoot.match_flow
enum Stage { IDLE, SHOWN, VERIFY, OPEN, WAIT, WARM, PLAY }
const KEEP: Array[StringName]; const NOTICE_FAILED: StringName; const NOTICE_LOST: StringName; const NOTICE_REFUSED: StringName
const NOTICE_SAVE_FAILED: StringName; const NOTICE_FIRST_RUN: StringName; const NOTICE_MATCH_OVER: StringName   # shown on the pause menu, which stays open
var flow: ScreenFlow; var boot: BootFlow; var host: MatchHost; var stage: Stage; var request: MatchRequest; var warm_frames: int
var end_delay_s: float                            # test seam: >= 0 replaces screens.json match_end_delay_s
static func launch(p_flow: ScreenFlow, p_request: MatchRequest) -> bool   # -> LOADING; false without that edge
func setup(p_flow: ScreenFlow, p_boot: BootFlow) -> void
func end_with(mission: Dictionary) -> void        # APP-03: Results with the mission block, after the match-end delay
func leave(notice: StringName = &"") -> void      # to the main menu, `notice` a locale key shown there
func close() -> void                              # ends and frees the match (screen changes call it)
class_name MatchHost extends Node                 # everything one match owns; DevMatch builds on it too
const MOUNT_SCENE: String; const HUD_SCENE: String
var controller: MatchController; var content: ContentSet; var match_view: MatchView; var camera: Camera3D; var orbit: CameraIntentDriver
var rig: CameraRig; var overlay: CameraOverlay; var quality: QualityManager; var ui_host: MatchUiHost; var hud_root: HudRoot; var flight_hud: DevFlightHud
var mission_ui: MissionUi; var reduced_motion: bool; var altitude_m: float; var focus_deg: float; var pip_2d: bool; var hud_visible: bool
func open(request: MatchRequest, p_content: ContentSet) -> Result;  func build_view() -> Error;  func is_built() -> bool
func set_hud_shown(on: bool) -> void;  func planet_settled() -> bool;  func core_dir() -> Vector3;  static func tangent(dir: Vector3) -> Vector3
var command: MatchCommandHost;  func add_hud_layer(c: Control, below_hud: bool = false) -> void   # APP-05
class_name MatchScreen extends FlowScreen         # the MATCH screen: pause button; back / Esc / Android back = pause
signal pause_requested
var button: Button; var back_first: Callable; var pad_back: Callable   # () -> bool: something closed instead of pausing; pad B is this screen's
func takes_pad_back() -> bool
func handle_back() -> bool
class_name MatchResults extends RefCounted        # the Results screen's `result` dictionary
static func offline(r: MatchResult, reason: int, setup: MatchSetup) -> Dictionary;  static func online(info: MatchEndInfo, setup: MatchSetup) -> Dictionary
class_name MatchSaves extends RefCounted          # the quick save; UX-42 adds slots and autosave
const DIR: String; const QUICK: String
static func has(path: String = QUICK) -> bool;  static func write(controller: MatchController, path: String = QUICK) -> Error
class_name SkirmishSetup extends RefCounted
const MODE: StringName; const DOCTRINE: StringName; const HEIGHT_FILE: String; const ASSIST_PREFIX: String
static func maps() -> PackedStringArray;  static func difficulties(content: ContentSet) -> PackedStringArray
static func build(content: ContentSet, players: int, map_id: StringName, difficulty: StringName, seed_value: int, caps_profile: StringName = &"") -> MatchSetup
class_name SmokeRun extends Node                  # `-- --smoke-skirmish`: the CI export smoke
const FLAG: StringName; const OK_LINE: String; const TICKS: int; const LIMIT_MS: int
var match_flow: MatchFlow; var quit: Callable
func begin(p_match_flow: MatchFlow) -> void
```

## Invariants

- F1: LOADING is one frame of screen, the map's hash check (`LoadingJob`), the open, then the view drawn behind an opaque
  cover for at least `warm_frames` and until the planet queue is empty (and, online, the view holds structures; `warm_frames_max` caps it). An offline sim has
  ticked exactly once (or stands at the saved tick + 1) when MATCH shows; online ticks throughout.
- F2: the match lives only while the screen is in `KEEP`; entering any other screen frees it (nodes, HUD, controller;
  an online one leaves first). PAUSE stops an offline sim; SETTINGS over it keeps it stopped.
- F3: an offline MATCH_END shows Results after `match_end_delay_s` (Save is refused from that tick on); an online end routes by `OnlineScreens` (lost link =
  RECONNECTING, given up or refused = main menu with a notice).
- F4: every failure (unreadable save or map, refused join, load timeout, a LOADING entry without a request) returns to
  the main menu with a notice; LOADING never stays. A first run (`first_run`) says instead that the first mission could not be loaded.
- F5: nothing here is excluded from an export preset, and every shipped preset carries the maps the setup offers
  (`test_export_deps.gd`).

## Test entry points

- `godot/test/unit/app/test_match_flow.gd` (real BootRoot screens: setup -> LOADING -> MATCH -> pause / save / load /
  Continue -> Results -> menu, three matches leak no nodes, failures), `test_match_flow_online.gd` (LocalTransport),
  `test_export_deps.gd`

## Open items

- Offline matches give every slot the Vanguard doctrine and no Adjutant choice (the setup screen has neither yet).
- needs platform: web carries only Cradle until map packs download on demand (03 s11.2).
