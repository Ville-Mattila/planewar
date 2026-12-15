# app - MODULE.md

Contract for `godot/src/app/**` (01 s9.3, 06 s8). UX-24 lands the screen state machine; boot flow,
`match_controller` and `offline_host` arrive with their own tasks; `SettingsModel` (UX-28) is in `app/settings/MODULE.md`. A change to "Public API" or
"Invariants" is a contract change: update the contract tests first, in the same PR; `tools/gen_module_api.py --check`
must pass; <= 300 lines.

| Field | Value |
|---|---|
| Responsibility | Application glue: screen flow (state machine, back stack, focus), later boot, settings model, offline host. |
| Lane owner tier | Sonnet |
| May depend on | everything below it (`tools/deps.json`) |
| Must never touch | sim internals; only `offline_host.gd` may use `Thread` (non-web branch) |
| Autoloads used | `App` (stub) |
| Status | UX-24 ScreenFlow, UX-44 CameraIntentDriver, UX-51 ChaseHudHost and UX-39 MatchController (offline session) and UX-60 ChaseCameraDriver and UX-65 MatchView and UX-66 dev match entry and UX-67 CameraRig and TA-31 quality tiers and APP-01 boot (BootFlow, BootRoot, screen routes, start / age gates) implemented; everything else planned |

## Public API

```gdscript
# autoload: godot/src/app/app.gd (no class_name)
var quality: QualityManager; var prefs: BootPrefs; var settings: SettingsModel   # set by BootFlow at the pre-warm window; null before and in tools
class_name ScreenId extends RefCounted     # 06 s8 flowchart ids and edges
const BOOT: StringName; const START_GATE: StringName; const AGE_GATE: StringName; const MAIN_MENU: StringName
const ONLINE: StringName; const ACCOUNT: StringName; const QUEUE: StringName; const SETUP_CUSTOM: StringName
const SETUP_SKIRMISH: StringName; const SETUP_COOP: StringName; const CAMPAIGN: StringName; const BRIEFING: StringName
const REPLAYS: StringName; const REPLAY_VIEWER: StringName; const SETTINGS: StringName; const PROFILE: StringName
const LOBBY: StringName; const LOADING: StringName; const MATCH: StringName; const PAUSE: StringName
const SAVE_LOAD: StringName; const RECONNECTING: StringName; const RESULTS: StringName; const ABOUT: StringName   # ABOUT appended (APP-01)
static func all_ids() -> Array[StringName]
static func targets(from: StringName) -> Array[StringName]
static func clears_stack(id: StringName) -> bool
static func is_transient(id: StringName) -> bool
class_name FlowScreen extends Control      # base of every hosted screen
func enter(_args: Dictionary) -> void
func exit() -> void
func handle_back() -> bool
func initial_focus() -> Control
class_name ScreenFlow extends Node
signal screen_changed(id: StringName, args: Dictionary)
signal quit_requested
var current_id: StringName
var current: FlowScreen
func setup(host: Control) -> void
func register(id: StringName, factory: Callable) -> void
func register_scene(id: StringName, scene: PackedScene) -> void
func stack_depth() -> int
func stack_ids() -> Array[StringName]
func start(id: StringName, args: Dictionary = {}) -> bool
func go(id: StringName, args: Dictionary = {}) -> bool
func back() -> bool
func on_intent(kind: StringName, _payload: Dictionary) -> void
class_name BootFlow extends Node           # APP-01: the boot coroutine (01 s8.2, 06 s8 Boot states)
signal progress(state: StringName, fraction: float); signal finished(next: StringName, args: Dictionary); signal failed(state: StringName); signal remap_requested
const LOADING_CORE: StringName; const LOADING_MAP_PACK: StringName; const PREWARM: StringName; const ERROR_NO_WEBGL2: StringName; const WARN_STORAGE: StringName
const MENU_MARKER: String                  # "planewar: main_menu ready": the web smoke --ready-marker line
var prefs: BootPrefs; var probe: QualityProbe; var quality: QualityManager; var benchmark_enabled: bool; var prewarmed: int; var prewarm_ids: PackedStringArray
var storage_warning: bool; var user_activated_override: int   # -1 detect (test seam: 0 / 1 force)
func run(window: Node) -> void              # prefs -> defs (ContentDB.load_all_async) -> quality manager -> pre-warm + benchmark -> `finished(next, args)`
var settings: SettingsModel; var settings_path: String   # loaded + bound to `quality` at boot, `SettingsApplier.apply` on every write; signal remap_requested
func args_for(id: StringName) -> Dictionary; func menu_args() -> Dictionary; func diagnose_content(root: String = ContentDB.DEFS_ROOT) -> PackedStringArray
class_name BootLauncher extends Node       # the only script on boot.tscn; loads BootRoot at run time (autoloads do not compile under validate_scenes -s); var root: Node
class_name BootRoot extends Node           # ScreenFlow + BootFlow on a CanvasLayer; logs MENU_MARKER (web) on MAIN_MENU
signal main_menu_shown(ms_since_start: int);  var flow: ScreenFlow; var boot: BootFlow; var marker_sink: Callable; var auto_run: bool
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
class_name AgeGateScreen extends FlowScreen   # enum State { ENTRY, CONFIRM }
signal confirmed(band: StringName, locale_code: String)
var state: State; var band: AgeBand.Band; var now_year: int; var settings_path: String
func set_year_text(text: String) -> void; func confirm() -> bool; func choose_language(code: StringName) -> Error
func language_button(code: StringName) -> Button; func year_field() -> LineEdit; func confirm_button() -> Button
class_name ScreenHost extends FlowScreen      # hosts a ui ScreenBase (ui cannot name FlowScreen, D1); var inner: ScreenBase
static func make(scene: PackedScene) -> ScreenHost;  func pop_via(flow: ScreenFlow) -> bool
class_name ScreenRoutes extends RefCounted    # UX-25's six static screens + boot / gates registered on a ScreenFlow
static func register_all(flow: ScreenFlow, boot: BootFlow) -> void; static func args_for(id: StringName, boot: BootFlow) -> Dictionary; static func wire(flow: ScreenFlow, boot: BootFlow, id: StringName) -> void
static func wire_settings(flow: ScreenFlow, boot: BootFlow, inner: Control) -> void; static func on_menu_item(flow: ScreenFlow, boot: BootFlow, item: StringName) -> bool; static func on_age_confirmed(flow: ScreenFlow, boot: BootFlow, band: StringName) -> bool
class_name ChaseHudHost extends Node   # UX-51: feeds ChaseHud each frame from the active SimView for the possessed entity; looks up the GroundUnitDef
var hud: ChaseHud; var view: SimView; var local_player: int; var possessed_id: int; var shield_until_s: float   # match controller sets view / possessed_id
func active_id() -> int                      # possessed_id while alive and view.possessor == local_player, else 0
func refresh() -> void                       # _process calls it; pushes the input context, hides both widgets when nothing is possessed
var router: InputRouter; var bindings: BindingStore   # UX-58: input context sources
func bind_input(r: InputRouter, store: BindingStore) -> void   # connects input_class_changed / glyph_set_changed, pushes ChaseHud.set_input_context now
func set_bindings(store: BindingStore) -> void; func push_context() -> void   # a remap edit shows on the next refresh
class_name LoadingJob extends RefCounted   # TA-69: map output SHA-256 via ChunkedHasher, one budgeted step per frame
const META_FILE: String
var expected: Dictionary                     # file name -> hex digest from meta.json outputs
func begin(map_dir: String) -> Error         # reads meta.json, queues outputs; error = job already done
func step(budget_usec: int = ChunkedHasher.DEFAULT_BUDGET_USEC) -> bool   # true when all verified or failed
func is_done() -> bool
func error() -> Error                        # OK, ERR_FILE_CORRUPT on a digest mismatch
func progress() -> float
class_name CameraIntentDriver extends Node   # UX-44: router CAM_* intents -> OrbitController, RTS mode only
const TILT_DEG_PER_DU: float; const COMMANDER_SNAP_ALTITUDE: float; const MIN_GRAB_DT: float   # 0.15, 5000, 0.001
var controller: OrbitController; var router: InputRouter; var camera: Camera3D
var ray_source: Callable                     # Callable(Vector2) -> PackedVector3Array [origin, dir]; else camera rays
var core_dir: Vector3                        # own Core direction for Home and the compass in the polar cap
var tier_hook: Callable                      # UX-67: Callable(target_altitude_m) takes CAM_TIER_TOGGLE (the rig plays the snap); invalid = the plain zoom
func bind(r: InputRouter) -> void
func step(dt: float) -> void                 # held pan, controller.update, camera transform; _process calls it
func on_intent(kind: StringName, payload: Dictionary) -> void
func compass_tap() -> void;  func toggle_north_up() -> void;  func follow(dir: Vector3, on: bool = true) -> void
class_name QualityProbe extends RefCounted      # TA-31: platform facts for the tier choice (03 s13, 06 s9.3-9.4)
const DECK_ENV: String; const SOFTWARE_ADAPTERS: PackedStringArray
var adapter_name: String; var processor_count: int; var is_deck: bool; var is_mobile: bool; var is_web: bool; var is_web_mobile: bool
static func detect() -> QualityProbe;  func is_software() -> bool;  func is_phone() -> bool
class_name QualitySelector extends RefCounted   # TA-31: pure p90 rule (06 s9.3) + platform ceiling; ids ordered low, medium, high
const P90_FRACTION: float                  # 0.9; the 12 / 22 / 10 ms and 4-core values are QualityBenchmarkDef fields
static func p90(samples: PackedFloat32Array) -> float;  static func rule_index(p90_ms: float, phone: bool, b: QualityBenchmarkDef) -> int;  static func ceiling_index(probe: QualityProbe, b: QualityBenchmarkDef) -> int
static func pick(p90_ms: float, probe: QualityProbe, ids: Array[StringName], b: QualityBenchmarkDef) -> StringName;  static func default_id(probe: QualityProbe, ids: Array[StringName], b: QualityBenchmarkDef) -> StringName
class_name QualityDownshift extends RefCounted  # TA-31: rolling 10 s average frame time > target x 1.25 for 20 s
const BUCKET_S: float; const MAX_SAMPLE_S: float
var target_fps: int; var window_s: float; var over_factor: float; var sustain_s: float; var over_s: float   # window / factor / sustain from QualityBenchmarkDef.downshift_*
func _init(p_target_fps: int = 60, b: QualityBenchmarkDef = null) -> void
func limit_s() -> float;  func average_s() -> float;  func feed(dt: float) -> bool;  func rearm(p_target_fps: int) -> void
class_name QualityBenchmark extends Node        # TA-31: 03 s13's 2 s micro-benchmark (20 depth-5 chunks, 400 icons) inside the pre-warm window
signal finished(p90_ms: float, samples: int)
const ICON_SIZE_M: float; const ICON_SPREAD_M: float; const VIEW_DIST_M: float; const MIN_SAMPLES: int; const MIN_VIEWPORT_PX: int
var cfg: QualityBenchmarkDef; var elapsed_s: float; var samples: PackedFloat32Array; var result_p90_ms: float; var work_override: Callable   # work_override: test seam, Callable() -> float ms
func begin(terrain: Terrain, with_viewport: bool = true, p_cfg: QualityBenchmarkDef = null) -> void;  func is_running() -> bool;  func step(delta: float) -> void   # ends before a frame would pass cfg.duration_s; INF p90 with no sample
class_name QualityApplier extends RefCounted    # TA-31: engine-level 03 s13 rows: scaling_3d, MSAA, sun shadows, mesh LOD threshold (per platform: 1.0 PC / 3.0 mobile + web), max_fps (30 on a phone; vsync when uncapped)
static func apply_engine(tier: QualityTierDef, probe: QualityProbe, viewport: Viewport, sun: DirectionalLight3D, tiers: Array[QualityTierDef] = []) -> float
static func msaa_of(samples: int) -> Viewport.MSAA;  static func lod_threshold(raw: Dictionary, probe: QualityProbe, tiers: Array[QualityTierDef] = []) -> float;  static func max_fps_for(tier: QualityTierDef, probe: QualityProbe) -> int;  static func target_fps_for(tier: QualityTierDef, probe: QualityProbe) -> int;  static func apply_shadows(shadows: Variant, sun: DirectionalLight3D) -> void
class_name QualityTargets extends RefCounted    # TA-31: the live per-match objects a tier is written into
var planet_cfg: PlanetTierConfig; var view_cfg: EntityViewConfig; var renderer: PlanetRenderer; var projectiles: ProjectilePools; var trails: TrailPool; var vfx_pool: VfxPool; var sun: DirectionalLight3D
class_name QualityLive extends RefCounted       # TA-31: per-match rows applied in place (planet K / depth / builds / chunk cap / detail, entity cap, icon band, projectile pool, trails, particle quads)
static func apply(tier: QualityTierDef, t: QualityTargets) -> void
class_name QualityBudget extends RefCounted     # TA-31: light and puff caps published for ART-19 (no node consumer yet)
const DEFAULT_PUFF_CAP: int
var local_lights: int; var explosion_lights: int; var puff_cap: int
static func from_dict(d: Dictionary) -> QualityBudget
class_name QualityManager extends Node         # TA-31: active tier, selection, benchmark verdict, settings hook, downshift; MatchView.quality binds a match to it
signal tier_changed(tier: QualityTierDef, reason: StringName)
const PREF_AUTO: StringName; const KEY_PREF: String; const KEY_AUTO: String; const REASON_DEFAULT: StringName; const REASON_BENCHMARK: StringName; const REASON_SETTING: StringName; const REASON_DOWNSHIFT: StringName
var tiers: Array[QualityTierDef]; var probe: QualityProbe; var current: QualityTierDef; var budget: QualityBudget; var preference: StringName; var auto_tier: StringName
var downshifts: int; var monitoring: bool; var viewport: Viewport; var bench: QualityBenchmarkDef; var monitor: QualityDownshift
func setup(p_tiers: Array[QualityTierDef], p_probe: QualityProbe, p_viewport: Viewport, p_bench: QualityBenchmarkDef = null) -> Error   # p_bench = ContentDB.quality_benchmark
func tier_ids() -> Array[StringName];  func index_of(id: StringName) -> int;  func needs_benchmark() -> bool
func start_benchmark(host: Node, terrain: Terrain = null) -> QualityBenchmark;  func on_benchmark(p90_ms: float) -> void
func apply_prefs(prefs: Dictionary) -> void;  func to_prefs() -> Dictionary;  func set_preference(id: StringName) -> void   # settings hook: keys quality_tier ("auto" | id), quality_auto_tier
func bind_live(targets: QualityTargets) -> void;  func unbind_live() -> void
func step(delta: float) -> bool;  func downshift() -> bool
class_name MatchSlot extends RefCounted      # UX-39: one slot of a MatchSetup
var slot: int; var team: int; var doctrine: StringName; var kind: int; var difficulty: StringName   # kind = PlayerTable.KIND_HUMAN / KIND_BOT; difficulty = bot_profiles tier id
static func make(p_slot: int, p_team: int, p_doctrine: StringName, p_kind: int, p_difficulty: StringName = &"normal") -> MatchSlot
func to_dict() -> Dictionary;  static func from_dict(d: Dictionary) -> MatchSlot
class_name MatchSetup extends RefCounted     # UX-39: map id, seed, mode, caps override, local slot, slots; JSON round trip
var map_id: StringName; var seed_value: int; var mode: StringName; var caps_profile: StringName; var local_slot: int; var slots: Array[MatchSlot]
func add(s: MatchSlot) -> MatchSetup;  func slot_of(slot: int) -> MatchSlot;  func teams() -> PackedInt32Array
func to_dict() -> Dictionary;  static func from_dict(d: Dictionary) -> MatchSetup
class_name MatchWorldBuilder extends RefCounted   # UX-39: SimWorld from a setup; static
const MAPS_ROOT: String; const FEATURES_FILE: String;  static var last_error: String
static func map_dir(setup: MatchSetup) -> String;  static func rules_for(setup: MatchSetup, content: ContentSet) -> MatchRules
static func build_world(setup: MatchSetup, content: ContentSet, debug_commands: bool = false) -> SimWorld   # load_map, add_player, spawn_start_kit at start_slots, Cold Trap cells; null + last_error
static func make_driver(setup: MatchSetup, content: ContentSet, w: SimWorld) -> AiDriver                      # AiSession.make
static func register_kit_units(w: SimWorld, d: AiDriver) -> void                                              # drains the kit SPAWN events into d.on_event
class_name MatchSave extends RefCounted      # UX-39: magic "PWMS", FORMAT 1, JSON header (setup, tick), SimWorld.serialize bytes
const MAGIC: PackedByteArray; const FORMAT: int; const HEAD_BYTES: int
var setup: MatchSetup; var tick: int; var world_bytes: PackedByteArray
static func pack(p_setup: MatchSetup, p_tick: int, p_world: PackedByteArray) -> PackedByteArray;  static func unpack(bytes: PackedByteArray) -> MatchSave   # null on a short / foreign / other-FORMAT file
class_name LocalRenderPose extends RefCounted   # UX-39: two-tick interpolation of the possessed pose until Prediction.render_state (NET-18)
var has_pose: bool
func reset() -> void;  func push(pos: Vector3, basis: Basis) -> void;  func sample(alpha: float) -> Transform3D
class_name BombPredictor extends RefCounted     # UX-39: 06 s6.3 predictor, 15 Hz, 8 s, Ballistics.predict_impact; structures measured as the bomb measures them (CB4 rectangle, not a disc)
const HZ: int; const HORIZON_S: float; const HIT_RADIUS_M: float   # 15, 8.0, 15.0
func _init(content: ContentSet) -> void
func impact(p: Vector3, v: Vector3, terrain: Terrain) -> Vector4               # xyz, w time; Ballistics.NO_IMPACT
func hit_at(point: Vector3, team: int, view: SimView) -> bool                  # enemy structure footprint (the CB4 rectangle: Blast.rect_distance on SimView.basis, footprint[0] cells along fwd x up, [1] along fwd) or enemy ground unit centre within 15 m
func hit_predicted(id: int, view: SimView, terrain: Terrain) -> bool
class_name AssistContextFiller extends RefCounted   # UX-39: fills the possessed ship's AssistContext each tick
const TARGET_RANGE_M: float                     # 1000
var ctx: AssistContext; var predictor: BombPredictor
func _init(content: ContentSet) -> void
func on_possess(id: int, view: SimView) -> void  # reads the ship def: secondary_is_bomb; 0 = released
func ship_id() -> StringName                      # UX-62: def id of the possessed ship, &"" while none
func fill(id: int, slot: int, view: SimView, terrain: Terrain) -> void   # valid only for a live ship possessed by `slot`
class_name ChaseCameraDriver extends Node   # UX-60: Chase tier while the local slot possesses, OrbitController otherwise; hard cut both ways (UX-14 adds the transition)
var chase: ChaseController; var camera: Camera3D; var orbit: CameraIntentDriver; var match_ctl: MatchController
func bind(mc: MatchController, orbit_driver: CameraIntentDriver, cam: Camera3D, content: ContentSet) -> void   # turns orbit_driver's own _process off; this node steps it
func step(dt: float) -> void                 # orbit.step, then chase.follow(render_pose(alpha), vel, boost_state == 1) + update -> camera transform and fov; _process calls it
func is_chase() -> bool
const GROUND_FRAME_K: float                  # UX-67: 35 / 6 (06:456): a ground def without its own chase_distance_m is framed from K x bounding_radius, outside the hull
var hold_released: bool; var write_camera: bool   # UX-67: keep following a released entity until drop(); false = a CameraRig places the camera from chase.xform
func follow_now(dt: float) -> bool           # UX-67: feeds ChaseController the followed entity (possessed = render_pose, else the view); false while none
func followed_id() -> int;  func prepare(id: int) -> bool;  func drop() -> void   # prepare = Chase tier set up before the sim confirmed the possess; drop = end the Chase tier
class_name CameraRig extends Node            # UX-67: the match's camera (06 s5.1, s5.4, s5.5); MatchView.camera_hook = step; owns the ChaseCameraDriver, TransitionPlayer, NearFarPolicy, DeathCam
signal tier_changed(tier: int); signal transition_finished(kind: int); signal reason_toast(text: String); signal death_cam_done(wreck: Vector3)
enum Tier { CHASE, TACTICAL, COMMANDER };  enum Src { CHASE, ORBIT, FROZEN }
const TOAST_PILOTED: StringName; const TOAST_DENIED: StringName    # locale keys hud.toast.piloted_by ("Piloted by {name}") / hud.toast.cannot_possess
var tier: Tier; var driver: ChaseCameraDriver; var orbit: CameraIntentDriver; var camera: Camera3D; var match_ctl: MatchController
var player: TransitionPlayer; var death: DeathCam; var near_far: NearFarPolicy; var names: Dictionary; var toasts: int; var reduced_motion: bool
var xform: Transform3D; var fov: float; var near: float; var far: float; var fade: float   # what the Camera3D got this frame
func bind(mc: MatchController, orbit_driver: CameraIntentDriver, cam: Camera3D, content: ContentSet, tuning: CameraTuning = null) -> void   # hooks possess_requested / possess_rejected / possession_changed and orbit_driver.tier_hook
func step(dt: float) -> void                 # death check, orbit ground_h, driver.step, then the move / death cam / tier pose, then camera transform + fov + near + far
func on_possess_requested(id: int) -> void;  func on_possess_rejected(id: int, result: CommandResult) -> void
func is_moving() -> bool;  func in_death_cam() -> bool
class_name CameraOverlay extends Control     # UX-67: the reduced-motion black fade (rig.fade) and the reason toast (hud.json toast_s); mount under a CanvasLayer; never takes input
func bind(r: CameraRig) -> void;  func show_reason(text: String) -> void;  func tick(dt: float) -> void
class_name MatchController extends Node      # UX-39: the offline match; 30 Hz on the main thread, no Thread (TA-41 offline_host)
signal ticked(tick: int); signal possession_changed(id: int); signal paused_changed(on: bool)
signal possess_requested(id: int); signal possess_rejected(id: int, result: CommandResult)   # UX-67: possess() emits the first, then the second when the sim refuses
const MAX_CATCH_UP: int                      # 4 sim ticks per frame at most
var router: InputRouter; var bindings: BindingStore; var assists: AssistContextFiller; var render: LocalRenderPose
var setup: MatchSetup; var possessed_id: int; var last_error: String
func start(p_setup: MatchSetup, content: ContentSet, debug_commands: bool = false) -> Result
func load_bytes(bytes: PackedByteArray, content: ContentSet) -> Result;  func load_file(path: String, content: ContentSet) -> Result
func save_bytes() -> PackedByteArray;  func save_file(path: String) -> Error
func is_running() -> bool;  func session() -> ServerSession;  func world() -> SimWorld;  func view() -> SimView;  func terrain() -> Terrain
func events() -> Array[SimEvent];  func local_slot() -> int;  func tick() -> int
func alpha() -> float;  func render_pose(a: float) -> Transform3D       # camera hand-off: view + two-tick interpolation of the possessed entity
func advance(delta: float) -> void;  func tick_once() -> void           # frame driver (_physics_process) / one sim tick
func possess(id: int) -> CommandResult;  func release() -> CommandResult;  func submit(cmd: Command) -> CommandResult   # submit stamps player = local slot
func is_paused() -> bool;  func set_paused(on: bool) -> void
const CHASE_HUD_SCENE: String;  var hud_host: ChaseHudHost               # UX-54
func attach_hud(root: HudRoot) -> ChaseHudHost   # single-call (a second call returns the existing host, no duplicate HUD or connections); instantiates chase_hud.tscn under root; feeds view / possessed_id / shield_until_s on possession_changed and on start / load; layout on root.resized, set_profile on profile_changed; bind_input(router, bindings)
func apply_settings(prefs: Dictionary) -> void                          # AssistProfile.build_tuned from the content's assists.json snapshot -> InputRouter.set_assist_profile; also on input_class_changed
func assist_profile() -> AssistProfile                                   # UX-62: the live profile; theta_trim_deg is set for the possessed ship on every possess
class_name MatchView extends Node3D          # UX-65: the 03 s10.2 client frame loop of a running match (mount scene `scenes/app/match.tscn`: a plain Node3D, no script, because a script-bearing scene makes the exporter load the whole sim script graph and leak it at exit; the app adds `MatchView.new()` under it); builds sky, planet, pools, audio; _process drives them
const TIER_ID: String; const VFX_SLOTS: int; const PROJECTILE_RANGE_M: float; const ALL_TEAMS_MASK: int; const DEFAULT_FOV_DEG: float   # "medium" without a QualityManager
var controller: MatchController; var content: ContentSet; var camera: Camera3D; var sun_dir: Vector3; var tier: QualityTierDef
var quality: QualityManager; var planet_config: PlanetTierConfig; var view_config: EntityViewConfig   # TA-31: `quality` set before bind; its current tier is built and every change applied live
var renderer: PlanetRenderer; var entity_pool: EntityViewPool; var projectiles: ProjectilePools; var trails: TrailPool; var decals: DecalPool
var vfx_pool: VfxPool; var debris: DebrisPool; var weapon_driver: WeaponVfxDriver; var vfx_router: VfxRouter; var sfx_router: SfxRouter; var emitter: AudioEmitter
var trace: PackedStringArray; var trace_on: bool   # test seam: step names of the last frame (start, override, camera_hook, planet, entity_sync, projectile_sync, pool_updates, audio)
var camera_hook: Callable                    # UX-66: Callable(delta) run after the local override, before the planet plan
var rebuilds: int                            # world swaps seen (save / load)
func bind(p_controller: MatchController, p_content: ContentSet, p_camera: Camera3D) -> Error   # once, inside the tree; ERR_UNCONFIGURED without a running controller / content / camera
class_name DevMatchOptions extends RefCounted   # UX-66: command line of scenes/app/dev_match.tscn (dev only, excluded from every export preset)
const BOT_SLOTS: Array[int]; const LOCAL_SLOT: int; const DOCTRINE: StringName
var map_id: StringName; var bots: int; var difficulty: StringName; var seed_value: int; var hud: bool; var warp_ticks: int; var possess: StringName; var altitude_m: float; var frames: int; var seconds: float; var shot_path: String
static func parse(args: PackedStringArray) -> DevMatchOptions;  func to_setup() -> MatchSetup   # --map --bots --difficulty --seed --hud=0 --warp --possess=dart|crawler --alt --frames --seconds --shot
class_name DevMatchPick extends RefCounted      # UX-66: static SimView lookups for the dev keys
static func under_ray(view: SimView, origin: Vector3, dir: Vector3) -> int;  static func nearest_own(view: SimView, slot: int, def_id: int, from: Vector3) -> int;  static func own_structure(view: SimView, slot: int, def_id: int) -> int
class_name DevMatchProduction extends RefCounted   # UX-66: content/ui/dev_match.json PRODUCE list through MatchController.submit
var accepted: int; var spawned: int; var rejected: PackedStringArray
func queue_all(mc: MatchController, content: ContentSet, file: String = FILE) -> int   # REJECTED_PREREQ + spawn_if_prereq_missing falls back to a debug spawn beside the factory
static func clear_of_structures(v: SimView, content: ContentSet, p: Vector3, margin: float) -> bool   # UX-67: p + margin outside every structure's footprint circle (half the footprint diagonal); the debug-spawned unit and its Chase camera are placed by it
class_name DevFlightHud extends Node            # UX-66: FlightInstruments under the HudRoot, FlightHudData.from_state from the possessed render pose each frame; visible only for a possessed ship
var instruments: FlightInstruments; var controller: MatchController; var home_dir: Vector3
func attach(root: HudRoot, mc: MatchController) -> void;  func refresh() -> void
class_name DevMatch extends Node                # UX-66: the dev match; MatchController + MatchView (camera_hook = ChaseCameraDriver.step) + ChaseHud + DevFlightHud; keys P possess under cursor, F1 Dart, F2 Siege Crawler, F3 release, F9 ai_capture (user://captures/<tick>_<id>.json), F10 HUD switch
var auto_start: bool; var controller: MatchController; var match_view: MatchView; var rig: CameraRig; var chase: ChaseCameraDriver; var overlay: CameraOverlay; var hud_root: HudRoot; var flight_hud: DevFlightHud; var production: DevMatchProduction
func start(o: DevMatchOptions, content: ContentSet = null) -> Result;  func on_key(code: Key) -> void;  func possess_nearest(def: StringName) -> int;  func nearest_own_of(def: StringName) -> int;  func entity_under_cursor() -> int;  func ai_capture(id: int) -> String
class_name DevMatchLauncher extends Node        # UX-66: the only script of dev_match.tscn; loads dev_match.gd at run time (no sim graph in the scene script)
```

## Invariants
- `go` only follows `ScreenId.targets` edges; going to the stack top pops instead (Pause -> Match).
- `BOOT`, `START_GATE`, `AGE_GATE`, `LOADING`, `RESULTS` are never pushed; entering `MAIN_MENU`, `LOADING` or `RESULTS` clears the stack (no back from a match into Lobby/Briefing; Save/Load cycles stay bounded).
- `back()` pops only when the reverse edge exists in `ScreenId.targets`; `go`/`back` change the stack only after the new screen showed.
- `back()` asks `handle_back()` first, then pops; at an empty stack on `MAIN_MENU` it emits `quit_requested` (native only).
- B on gamepad arrives only as `Intents.BACK`; keyboard Esc (`ui_cancel`, key events only, joypad events ignored so one press pops once) and `NOTIFICATION_WM_GO_BACK_REQUEST` all call `back()`; `quit_on_go_back` is false.
- `CameraIntentDriver` reacts to `Intents.CAM_*` and `BUILD_ARM` only while the router is in `RTS`; in any other mode intents are ignored, held pan stops and an open grab ends, so flight modes never move the orbit camera. `CAM_PAN_VEL` is a held stick deflection (|vel| <= 1); a larger vector is a touch fling already carried by `grab_end` and is ignored.
- M1 (UX-39): one tick is `poll_gestures` -> `emit_rts_tick` -> `router.emit_tick` -> the possessed entity's input as `Command.pilot(local_slot, tick + 1)` through `SimWorld.apply_command` (what `ServerIngress` calls for a peer) -> `ServerSession.tick()` -> possession follow-up; the router's own `_physics_process` is off, so exactly one sample per sim tick. The controller creates no `DeviceMonitor`: the router owns it and class and glyphs are read through the router (Architect ruling PR #259).
- M2: `AssistContext.valid` is true after every tick on which the local slot possesses a live ship, false otherwise; `hook_available` is `WreckHookPrompt.from_view` on the possessed ship every tick (false while invalid), its slot count the doctrine-resolved `tow_slots` via `WreckHookPrompt.tow_slots_of` (as the sim); `secondary_is_bomb` is read from the ship def's secondary weapon (`kind == bomb`) on every possess; `bomb_hit_predicted` is the 06 s6.3 predictor at 15 Hz (held between runs) and only while the secondary is a bomb; structure distance = `Blast.rect_distance` on `SimView.basis` (the CB4 rectangle, `WorldDefs.build_cell_m()`), ground unit = centre distance; `InputRouter.set_assist_profile` runs at start, on `input_class_changed` and on `apply_settings`.
- M3: the router mode follows the possessed kind: ship FLIGHT, ground unit GROUND (UX-48's mapper; never the flight mappers), structure TURRET, nothing RTS; pause puts it in MENU and resume restores the mode of the moment.
- M6: a load seeds the fresh session's possession table from `SimView.player_state(local_slot).possessed` and follows it at once (mode, context, pose); `AssistState` (aim capture, cruise) is client memory and restarts on load.
- M4: a save is `SimWorld.serialize` (world, RNG, tick, AiDriver bytes) in a `MatchSave`; load rebuilds the driver with `AiSession.make` before `SimWorld.deserialize` (S4), so the next tick is the saved tick + 1 and the run stays byte-identical to an uninterrupted one. A load while paused stays paused. Every tick is a boundary: nothing is saved mid-tick.
- M5: a stall pays at most `MAX_CATCH_UP` ticks; the rest of the debt is dropped. The offline session runs on the main thread (`ServerSession.tick()` with no peers).
- V1 (UX-65): `MatchView._process` order is override pose -> `PlanetRenderer.update_view(PlanetView.from_camera)` (renderer's own `camera` stays unset) -> `EntityViewPool.sync` at `(tick - 1 + alpha) / tick_hz` -> `ProjectilePools.sync` (projectiles near the camera, `weapon_driver` set, `local_fire` on the FIRE1 rising edge of the router's `pilot_input`) -> trail / decal / vfx / debris `update` -> `AudioEmitter.update` with `listener_pos` = camera. Each tick's events go once each to `VfxRouter.drain` and `SfxRouter.drain` on the controller's `ticked` (catch-up ticks lose none). A changed `controller.world()` (load) rebuilds the effect pools and invalidates the entity pool the next frame; the planet renderer is rebuilt only for another map. The native limiter is added once per audio server.
- C2 (UX-67): `CameraRig.step` is the only writer of the Camera3D transform, fov, near and far while it is bound. Every Chase / Tactical / Commander change plays a `TransitionPlayer` move with both endpoints live each frame: POSSESS starts on `possess_requested` (before the sim answers), RELEASE on a release, SNAP on `CAM_TIER_TOGGLE`, RELEASE from the death pose when `DeathCam.is_done()`; a loaded world ends every move and cuts. `possess_rejected` calls `reverse()` only when the active move is POSSESS (kind checked first; a finished move plays a RELEASE back instead) and raises `reason_toast` once ("Piloted by <name>" for REJECTED_ALREADY_POSSESSED, else "cannot take control"). The death cam begins from the displayed pose, orbits the last followed position and hands back to the orbit view after `hold_s`; `death_cam_done` is the chooser's cue (06 s7.6). Reduced motion (`rig.reduced_motion`): 0.2 s fade-and-cut, no death orbit, no roll. Near / far each frame from `NearFarPolicy.planes` (idle) or the move's ln-interpolated near. Input is never gated on a move (01 s4.4).
- C3 (UX-67): a ground unit with no `presentation.camera.chase_distance_m` is framed at `GROUND_FRAME_K x bounding_radius` (Siege Crawler 41 m), never inside the hull.
- Q1 (TA-31): the tier is chosen by, in order, the `quality_tier` setting (a tier id), the stored benchmark verdict `quality_auto_tier`, the platform default (`QualitySelector.default_id`: HIGH PC / Android, MEDIUM Deck and web-desktop, LOW web-mobile and software adapters). The benchmark (06 s9.3 p90 rule, 2 s, inside the pre-warm window) runs once while `needs_benchmark()`; the platform ceiling caps it. Frame cost is `max(work + render cpu, render gpu)`, never the vsync-capped delta, and the first `WARMUP_FRAMES` are dropped; no usable sample reads INF (LOW).
- Q2: the runtime downshift (rolling 10 s average > 1.25 x the tier's target frame time for 20 s, only while `monitoring`) steps exactly one tier down for the rest of the session (a session ceiling; `quality_auto_tier` is not written, the next session selects afresh) and re-arms its window for the new tier's target. A phone measures against 30 fps (06 s9.3). Nothing but an explicit `set_preference` / `apply_prefs` ever raises the tier.
- Q3: a bound match (`bind_live`) is applied in place and bounded by the tier it was allocated for (chunk pool, entity views, projectile and trail multimeshes are never grown): live changes only lower; `unbind_live` re-evaluates the full choice for the next match. The physics tick is never touched (sim protocol constant).
- B1 (APP-01): boot order is prefs -> WebGL2 check (web with no adapter = ERROR_NO_WEBGL2) -> `ContentDB.load_all_async` -> `QualityManager` (selected from the stored prefs, published on `App`) -> pre-warm window (every `VfxPrewarm.load_list()` effect spawned once, then the 2 s benchmark only while `needs_benchmark()`, verdict persisted) -> hand-off by `BootRoute`: web without `navigator.userActivation.hasBeenActive` -> START_GATE; first run -> AGE_GATE; else MAIN_MENU. After the age prompt: LOADING with Mission 1 (`content/campaign/m01_*.json`) when one exists, else MAIN_MENU (`AGE_GATE -> MAIN_MENU` is an APP-01 edge). Storage blocked = WARN_STORAGE banner and a first run each launch. Entering MAIN_MENU on web logs `BootFlow.MENU_MARKER` once.
- B2: boot builds `SettingsModel` (load_file, bind(quality, null), `SettingsApplier.apply(snapshot())`); `apply_prefs` runs at bind and only when `quality_tier` changes (S4), so a downshift survives other saves.   B3: `ScreenHost.handle_back` is false while the host pops (`pop_via`), so a ui screen's own `handle_back -> back_requested` pops exactly once.
- Every shown screen ends with a focus owner inside it (`initial_focus()` or the first focusable descendant).

## Test entry points
- `godot/test/unit/app/test_screen_flow.gd`
- `godot/test/unit/ui/hud/test_chase_hud.gd` (UX-51: ChaseHudHost + ChaseHud with a LocalSimView)
- `godot/test/unit/app/test_chase_hud_host_input.gd` (UX-58: class switch and remap change the wreck-prompt label)
- `godot/test/unit/app/test_loading_job.gd`, `godot/test/unit/input/remap/test_binding_store_saves.gd` (TA-69)
- `godot/test/unit/app/test_chase_camera_driver.gd` (possess cut, 180-frame follow with no up flip, release back to orbit, re-possess)
- `godot/test/unit/app/test_camera_intent_driver.gd` (touch through InputRouter, mouse/gamepad intents, flight modes inert)
- `godot/test/unit/app/test_camera_rig.gd` (UX-67: possess -> release durations, continuity, near / far, rejected possess reverse + one toast, kind check, snap, death cam + hand-back, reduced motion, Crawler framing, world swap)
- `godot/test/unit/app/test_match_view.gd` (UX-65: 120 frames on tiny_test with a firing Dart; load rebuild; demo `test/perf/app/match_view_demo.tscn -- --frames=N --shot=<png>`)
- `godot/test/unit/app/test_match_controller.gd`, `test_match_controller_possess.gd`, `test_bomb_predictor.gd` (UX-39: start / pause / save / load / resume byte-identical, possession modes, AssistContext every tick, 14 m / 16 m predictor cases, render pose)
- `godot/test/unit/app/test_quality_selector.gd`, `test_quality_downshift.gd`, `test_quality_benchmark.gd`, `test_quality_applier.gd`, `test_quality_manager.gd`, `test_match_view_quality.gd` (TA-31: p90 rule and ceilings, downshift timing, 2 s window and warm-up, every engine row per tier, selection / settings hook / downshift / live rows)
- `godot/test/unit/app/test_match_controller_hud.gd` (UX-54: attach_hud, possess / release cycle through the host, load re-points the view, layout / profile)
- `godot/test/unit/app/test_boot_flow.gd`, `test_boot_root.gd`, `test_boot_route.gd`, `test_boot_prefs.gd`, `test_age_band.gd`, `test_age_gate_screen.gd`, `test_screen_routes.gd` (APP-01: states, pre-warm count, benchmark once, settings hook, start gate, WebGL2 / storage, marker, six screens + args, age prompt)
- `godot/test/unit/app/test_dev_match.gd` (UX-66: PRODUCE list, 300 ticks + possess a Dart by Intents.POSSESS, injected input moves it, F3 release -> AUTO, Siege Crawler GROUND, HUD switch, ai_capture)

## Open items
- TA-31: the Deck 60 -> 30 fps drop (06 s9.4, p95 > 25 ms) and the planet mesher variant per tier (only A until S-WORLD-1) are not implemented; local lights are published, not applied (ART-19).
- TA-31: UX-33 owns mobile battery saver / thermal; the benchmark, p90, core-cap and downshift values live in `quality_tiers.json` `benchmark` (`QualityBenchmarkDef`), the Deck scale in the MEDIUM row; `QualityBudget` (local / explosion lights, puff cap) has no node consumer until ART-19.
- APP-01: settings / lobby / loading / match screens register in `ScreenRoutes` from their tasks (UX-28, UX-69); Boot progress inside LOADING_CORE is coarse (0 / 1): per-file progress needs a `ContentDB` signal (needs content). UX-35 owns the month question and under-13 locks of the age prompt.
- UX-39: `MatchWorldBuilder._mark_cold_traps` is a stopgap, removed by GD-61 (`SimWorld.load_map` will mark the cells). The frame fill with no peer or replay is measured by TA-41 (TickBudget INTEREST..REPLAY next to SIM), no server change now. `ContentDB` gives no `ContentSet` until CONTENT-10. `Prediction.render_state` (NET-18) replaces `LocalRenderPose`.
- UX-65: the possessed pose reaches the pool through `set_local_override(possessed_id, render_pose(alpha))` every frame (without it the possessed ship draws wrong). `MatchView.camera_hook` is where UX-66 binds the chase / orbit camera driver (UX-60 `ChaseCameraDriver`); until then the camera is placed by the caller (`match_view_demo.gd`).
- C1 (UX-60, UX-67 hosts it in `CameraRig`): `ChaseCameraDriver` owns the Camera3D transform and fov while the local slot possesses a live entity (Chase tier: ships FLIGHT, ground units GROUND, towers TURRET; D0 and dive stretch from that unit's def, tuning from camera.json) and is fed `render_pose(alpha())`, never a raw tick; on release or death the OrbitController pose is applied again (hard cut, `reset()` on every possess; the rig plays the moves). The orbit driver is stepped by the chase driver, not by its own `_process`. Binding point: UX-66 (dev match entry) constructs and `bind`s the driver, and UX-65's MatchView feeds `pool.set_local_override` from `render_pose(alpha())`.
- D1 (UX-66): `dev_match.tscn`, `dev_match*.gd` and `content/ui/dev_match.json` are excluded from every export preset (`exclude_filter`); the scene is a plain Node with the launcher script only. A Siege Crawler needs an Outpost (`requires`), which the start kit lacks, so its PRODUCE is REJECTED_PREREQ and the dev list falls back to a debug spawn (`needs content` if a PRODUCE-able list is wanted).
