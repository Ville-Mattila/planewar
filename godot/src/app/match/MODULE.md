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
# owns: godot/src/app/match_request.gd godot/src/app/match_host.gd godot/src/app/match_flow.gd godot/src/app/match_screen.gd godot/src/app/match_results.gd godot/src/app/match_saves.gd godot/src/app/skirmish_setup.gd godot/src/app/smoke_run.gd godot/src/app/safe_file.gd godot/src/app/autosave.gd godot/src/app/save_menu.gd godot/src/app/all_seeing_view.gd godot/src/app/spectator_host.gd godot/src/app/replay_match_controller.gd
class_name MatchRequest extends RefCounted        # one match from any source
enum Source { NEW, SAVED, ONLINE, REPLAY }
var source: Source; var setup: MatchSetup; var save_path: String; var transport: Transport; var connectors: Array[Callable]
var slot: int; var join_token: PackedByteArray; var role: int; var debug_commands: bool; var mission: MissionSession
var prepare: Callable                             # Callable(MatchController) -> Result, after start / load / join, before the view
static func skirmish(p_setup: MatchSetup) -> MatchRequest;  static func saved(path: String) -> MatchRequest
static func online(p_transport: Transport, p_slot: int, token: PackedByteArray, p_connectors: Array[Callable] = []) -> MatchRequest
static func watch(p_transport: Transport, token: PackedByteArray, p_connectors: Array[Callable] = []) -> MatchRequest
static func replay(path: String) -> MatchRequest
func map_id() -> StringName                       # &"" online or for an unreadable save
func make_controller() -> MatchController;  func open(controller: MatchController, content: ContentSet) -> Result
class_name MatchFlow extends Node                 # BootRoot.match_flow
enum Stage { IDLE, SHOWN, VERIFY, OPEN, WAIT, WARM, PLAY }
const KEEP: Array[StringName]; const NOTICE_FAILED: StringName; const NOTICE_LOST: StringName; const NOTICE_REFUSED: StringName
const NOTICE_SAVE_FAILED: StringName; const NOTICE_FIRST_RUN: StringName; const NOTICE_MATCH_OVER: StringName   # shown on the pause menu, which stays open
const NOTICE_REPLAY_DAMAGED: StringName; const NOTICE_REPLAY_VERSION: StringName   # main menu (A-213)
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
func set_hud_shown(on: bool) -> void;  func add_autosave(interval_s: float) -> void;  func planet_settled() -> bool;  func core_dir() -> Vector3;  static func tangent(dir: Vector3) -> Vector3
var command: MatchCommandHost;  func add_hud_layer(c: Control, below_hud: bool = false) -> void   # APP-05
class_name MatchScreen extends FlowScreen         # the MATCH screen: pause button; back / Esc / Android back = pause
signal pause_requested
var button: Button; var back_first: Callable; var pad_back: Callable   # () -> bool: something closed instead of pausing; pad B is this screen's
func takes_pad_back() -> bool
func handle_back() -> bool
class_name MatchResults extends RefCounted        # the Results screen's `result` dictionary
static func offline(r: MatchResult, reason: int, setup: MatchSetup) -> Dictionary;  static func online(info: MatchEndInfo, setup: MatchSetup) -> Dictionary
class_name MatchSaves extends RefCounted          # UX-42: autosave, three manual slots, the old quick save
enum State { EMPTY, OK, INCOMPATIBLE, DAMAGED }
const DEFAULT_DIR: String; const EXT: String; const AUTOSAVE: StringName; const QUICK: StringName; const MANUAL: Array[StringName]
static var dir: String                             # tests point it elsewhere
static func path(id: StringName) -> String;  static func has(id: StringName) -> bool;  static func ids() -> Array[StringName];  static func any() -> bool
static func file(id: StringName) -> String;  static func whole(bytes: PackedByteArray) -> bool;  static func probe_file(p: String, content: ContentSet) -> Dictionary   # the slot or its .tmp / .bak
static func write(controller: MatchController, id: StringName) -> Error
static func probe(id: StringName, content: ContentSet) -> Dictionary        # {state, map, players, tick, unix, reason?}
static func older_copy(p: String) -> bool;  const OLDER_COPY: StringName    # p is the .bak of a damaged file: the Load row and Continue say so
static func newest_loadable(content: ContentSet) -> String                   # "" none: Continue is off
static func trial(id: StringName, content: ContentSet) -> State              # deserializes into a throwaway world
class_name SafeFile extends RefCounted             # .tmp, read back, old file to .bak, then into place: no failure or kill costs the last whole copy
const TMP_SUFFIX: String; const BAK_SUFFIX: String
static var store: Callable; static var move: Callable      # test seams (a full disk; a locked file, a kill)
static func exists(path: String) -> bool;  static func pick(path: String, whole: Callable = Callable()) -> String
static func write(path: String, bytes: PackedByteArray, whole: Callable = Callable()) -> Error
class_name Autosave extends Node                   # offline only, on match time (screens.json autosave_interval_s) and on app pause
signal written(err: Error)
var interval_ticks: int
static func make(p_controller: MatchController, interval_s: float, tick_hz: int) -> Autosave
func save_now() -> bool
class_name SaveMenu extends RefCounted             # the Save / Load screen's glue
static func args(mode: String, content: ContentSet, in_match: bool = true) -> Dictionary;  static func refusal(path: String, error: Error, content: ContentSet) -> StringName;  static func rows(mode: String, content: ContentSet) -> Array[Dictionary]
static func wire(flow: ScreenFlow, screen: SaveLoadScreen, controller: MatchController, content: ContentSet, over: bool) -> void
static func save(screen: SaveLoadScreen, controller: MatchController, content: ContentSet, id: StringName, over: bool) -> void
static func load_slot(flow: ScreenFlow, screen: SaveLoadScreen, content: ContentSet, id: StringName) -> void
class_name AllSeeingView extends SimView           # a SimView with no fog (every method delegated)
var base: SimView
func alive(id: int) -> bool;  func pos(id: int) -> Vector3;  func vel(id: int) -> Vector3;  func basis(id: int) -> Basis
func def_id(id: int) -> int;  func owner(id: int) -> int;  func team(id: int) -> int;  func hp01(id: int) -> float
func fuel01(id: int) -> float;  func ammo(id: int) -> int;  func bombs(id: int) -> int;  func control_state(id: int) -> int
func possessor(id: int) -> int;  func ids_in_cell(cell: int) -> PackedInt32Array;  func ids_near(p: Vector3, p_radius: float, mask: int) -> PackedInt32Array;  func stockpile(p_team: int) -> Vector3
func visible_to(t: int, id: int) -> bool;  func tick() -> int;  func visible_ids(_t: int) -> PackedInt32Array;  func visible_enemy_ships(p_team: int, out: PackedInt32Array) -> int
func ships() -> PackedInt32Array;  func structures() -> PackedInt32Array;  func wrecks() -> PackedInt32Array;  func flags(id: int) -> int
func radius(id: int) -> float;  func def_kind(id: int) -> int;  func cargo(id: int) -> float;  func cargo_kind(id: int) -> int
func link(id: int) -> int;  func boost_state(id: int) -> int;  func boost_cooldown01(id: int) -> float;  func flip_cooldown01(id: int) -> float
func rockets(id: int) -> int;  func dock_state(id: int) -> int;  func service_progress(id: int) -> Vector3;  func service_state(id: int) -> int
func pad_queue(pad: int) -> PackedInt32Array;  func pad_occupant(pad: int) -> int;  func nearest_friendly_pad(id: int) -> int;  func order_head(id: int) -> OrderSpec
func order_issuer(id: int) -> int;  func pending_order(id: int) -> OrderSpec;  func incoming_rockets(id: int) -> int;  func projectiles_near(p: Vector3, r: float, team_mask: int) -> PackedInt32Array
func overlay(id: int) -> int;  func ai_tag(id: int) -> int;  func field_remaining(node: int) -> int;  func path_grid_version(face: int) -> int
func stockpile_cap(p_team: int) -> Vector2i;  func power_balance(p_team: int) -> Vector2;  func unit_count(player: int) -> int;  func supply01(id: int) -> float
func shield01(id: int) -> float;  func wreck_ore(id: int) -> float;  func wreck_life_s(id: int) -> float;  func production_queue(factory: int) -> PackedInt32Array
func production_progress01(factory: int) -> float;  func tech_available(p_team: int, p_def_id: int) -> bool;  func auto_replenish_target(player: int, p_def_id: int) -> int;  func player_score(slot: int) -> Vector2i
func landing_grade_last(id: int) -> int;  func barrel_elevation(id: int) -> float;  func team_owed(p_team: int) -> Vector2;  func team_state(p_team: int) -> TeamStateView
func player_state(slot: int) -> PlayerStateView;  func terrain_height(dir: Vector3) -> float;  func match_arc() -> int;  func match_phase() -> int
func match_clock_s() -> float;  func read_poses(ids: PackedInt32Array, p_pos: PackedVector3Array, rot: PackedVector4Array) -> int
class_name SpectatorHost extends Node              # MatchHost.spectator: the overlay and the follow camera once only watching is left
signal started
const SCENE: String; const ROWS_PERIOD_S: float
var match_host: MatchHost; var overlay: SpectatorOverlay; var active: bool; var following: int
static func should_spectate(mc: MatchController) -> bool
func step(by: int) -> void;  func pick_player(slot: int) -> void;  func follow_id(id: int) -> void
func toggle_free() -> void;  func toggle_players() -> void;  func close_list() -> bool
class_name ReplayMatchController extends MatchController   # a .pwr behind the same calls; commands refused
var client: ClientSession; var reader: ReplayReader; var playing: bool; var speed: float; var playhead: float; var names: Dictionary
func open_replay(path: String, content: ContentSet) -> Result   # ERR_FILE_UNRECOGNIZED other version, ERR_FILE_CORRUPT unreadable
func advance(delta: float) -> void;  func tick_once() -> void;  func at_end() -> bool;  func toggle_play() -> void
func cycle_speed(direction: int) -> void;  func seek_by(seconds: float) -> void;  func seek_to(target: float) -> void
func position_s() -> float;  func length_s() -> float
func is_running() -> bool;  func start(_setup: MatchSetup, _content_set: ContentSet, _debug_commands: bool = false) -> Result;  func session() -> ServerSession
func world() -> SimWorld;  func view() -> SimView;  func terrain() -> Terrain
func events() -> Array[SimEvent];  func tick() -> int;  func submit(_cmd: Command) -> CommandResult
func is_paused() -> bool;  func set_paused(on: bool) -> void;  func save_bytes() -> PackedByteArray
func save_file(_path: String) -> Error;  func load_bytes(_bytes: PackedByteArray, _content_set: ContentSet) -> Result;  func load_file(_path: String, content: ContentSet) -> Result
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

- F6: a save is written beside the old one and renamed over it; a slot that cannot be loaded leaves the running match.
- F7: once a player only watches (`SpectatorHost.should_spectate`), `MatchController.spectating` refuses every command.

## Test entry points

- `godot/test/unit/app/test_match_flow.gd` (real BootRoot screens: setup -> LOADING -> MATCH -> pause / save / load /
  Continue -> Results -> menu, three matches leak no nodes, failures), `test_match_flow_online.gd` (LocalTransport),
  `test_export_deps.gd`
- UX-42: `test_safe_file.gd`, `test_match_saves.gd`, `test_replay_viewer.gd`, `test_all_seeing_view.gd`,
  `godot/test/net/client/test_interest_hint.gd`

## Open items

- Offline matches give every slot the Vanguard doctrine and no Adjutant choice (the setup screen has neither yet).
- needs platform: web carries only Cradle until map packs download on demand (03 s11.2).
