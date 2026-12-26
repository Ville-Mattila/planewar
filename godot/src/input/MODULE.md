# input - MODULE.md

Contract for `godot/src/input/**` (06 s2-s3; UX-03). A change to "Public API" or "Invariants" is a contract change:
update the contract tests first, in the same PR (ADR-11); `tools/gen_module_api.py --check` must pass; <= 300 lines.

| Field | Value |
|---|---|
| Responsibility | Turns device events into (a) the active input class and glyph set and (b) one `PilotInput` per sim tick in flight modes and `intent` signals for RTS/UI actions. Does not know the sim, `SimView` or any Control; touch HUD controls drive InputMap actions that mappers read. |
| Lane owner tier | Sonnet |
| May depend on | `core`; the sim public type `PilotInput` only (`tools/deps.json`) |
| Must never touch | `sim` beyond `PilotInput`, `net`, `ui`, `camera`, `presentation`, `content` loaders, `app` |
| Autoloads used | none |
| Status | implemented: UX-03 (router, class, intents), UX-05 (DIRECT mappers), UX-04 (touch), UX-48 (ground), UX-07 (assists), UX-45 / UX-71 (RTS) |

## Public API

Anything not listed is private. Source: 06 s2.1-s2.5.

```gdscript
class_name InputClass extends RefCounted       # classes, boot default, assist-tier defaults (s2.4)
enum Kind { TOUCH, GAMEPAD, POINTER }
const TIER_RAW: int; const TIER_STANDARD: int; const TIER_FULL: int            # 0, 1, 2 (ordered; min() picks the weaker)
static func boot_class_from(mobile: bool, web_touch: bool, steam_deck: bool) -> int
static func boot_class() -> int                                                # OS features and SteamDeck=1 env
static func default_tier(kind: int) -> int                                     # touch Full, gamepad Standard, pointer Raw
static func ranked_tier(match_class: int, active_class: int) -> int            # min of both defaults; match_class < 0 = offline

class_name DeviceMonitor extends RefCounted    # active class and glyph set from raw events (s2.4)
const AXIS_THRESHOLD: float; const MOTION_DU: float; const MOTION_WINDOW_MS: int; const LAYOUT_PERSIST_MS: int   # 0.35, 4, 100, 500
var active_class: int
var glyph_set: StringName
var key_bound: Callable                        # optional Callable(InputEventKey) -> bool; default consults InputMap
func _init(boot_class: int = InputClass.Kind.POINTER, du_per_px: float = 1.0) -> void
func classify(event: InputEvent, now_ms: int) -> int                           # qualifying class or -1
func feed(event: InputEvent, now_ms: int) -> bool                              # true when class or glyph set changed
func layout_class(now_ms: int) -> int                                          # follows active class after 0.5 s or on a press
static func default_glyphs(kind: int) -> StringName
static func glyphs_for_joy_name(joy_name: String) -> StringName                # &"xbox" &"ps" &"nintendo" &"deck" &"generic"

class_name InputRouter extends Node            # not an autoload; process_physics_priority = -10
enum Mode { MENU, FLIGHT, TURRET, GROUND, RTS, PLACEMENT, TEXT, PEEK }
signal pilot_input(input: PilotInput)                  # once per sim tick in FLIGHT, TURRET, GROUND, PEEK
signal intent(kind: StringName, payload: Dictionary)   # s2.5
signal input_class_changed(kind: int)
signal glyph_set_changed(glyphs: StringName)           # &"kbm" &"xbox" &"ps" &"nintendo" &"deck" &"generic"
var sampler: Callable                                  # Callable() -> PilotInput raw sample; overrides the mappers when valid
var gamepad_mapper: GamepadFlightMapper                # sampled while the active class is GAMEPAD
var kbm_mapper: KbmFlightMapper                        # sampled while POINTER; fed MouseMotion.relative in flight modes
var touch_mapper: TouchFlightMapper                    # sampled while TOUCH
var ground_mapper: GroundMapper                        # sampled in GROUND by every class (UX-48); orbit leaves as FREE_LOOK {K_VEC}
var gestures: GestureRecognizer                        # fed every ScreenTouch/ScreenDrag; HUD sets its zones
var rts_mapper: RtsCameraMapper                        # RTS-mode mouse/keyboard/gamepad CAM_* intents (UX-45); HUD sets viewport_size
var rts_actions: RtsActionMapper                       # UX-71: the other 06 s3.3 intents; app keeps its context flags
var wing_radial_allowed: bool                          # app: true while no hostile within 800 m (06 s3.1)
var assist_state: AssistState                          # UX-07: per-pilot assist memory; reset by set_assist_profile
func set_assist_profile(profile: AssistProfile) -> void   # null = raw samples; also sets invert_pitch on the mappers
func set_assist_context(ctx: AssistContext) -> void       # app refreshes each tick; the stack runs in FLIGHT/PEEK, TURRET button gates only, never GROUND
func poll_gestures(now_ms: int) -> void                # gesture and RTS hold timers; called every physics tick
func route_event(event: InputEvent, now_ms: int) -> void
func emit_rts_tick(dt: float) -> void                  # held-input CAM_ROTATE/TILT/ZOOM (Q/E, RS, RT/LT); RTS only
func emit_tick() -> bool                               # emits pilot_input once in a flight mode; returns whether it did
static func is_flight_mode(m: Mode) -> bool
func input_class() -> int                              # 01 s9.4: active device class
func match_input_class() -> int                        # class locked at queue time; -1 offline
func set_match_input_class(kind: int) -> void
func set_mode(new_mode: Mode) -> void
func current_mode() -> Mode
func current_glyph_set() -> StringName

class_name Intents extends RefCounted          # s2.5 kinds (StringName consts) and payload keys
const SELECT: StringName; const SELECT_BOX: StringName; const SELECT_PAINT: StringName; const SELECT_SAME: StringName; const DESELECT: StringName; const ORDER_CONTEXT: StringName; const ORDER_MENU: StringName; const ORDER: StringName
const BUILD_ARM: StringName; const BUILD_MOVE: StringName; const BUILD_ROTATE: StringName; const BUILD_CONFIRM: StringName; const BUILD_CANCEL: StringName; const PRODUCE: StringName; const CANCEL_PRODUCE: StringName; const SET_REPLENISH: StringName; const DRAWER: StringName                       # UX-71 append: {open, index? | steps?}
const CAM_PAN_GRAB: StringName; const CAM_PAN_VEL: StringName; const CAM_ZOOM: StringName; const CAM_ROTATE: StringName; const CAM_TILT: StringName; const CAM_TIER_TOGGLE: StringName; const CAM_HOME: StringName; const FREE_LOOK: StringName
const JUMP_ALERT: StringName; const POSSESS: StringName; const REQUEST_POSSESS: StringName; const QUICK_FLY: StringName; const RELEASE: StringName; const PEEK: StringName; const HANDOVER_ACCEPT: StringName
const GROUP_SELECT: StringName; const GROUP_ASSIGN: StringName; const GROUP_JUMP: StringName; const PING_WHEEL: StringName; const PING: StringName; const WING_RADIAL: StringName
const FEED_FILTER: StringName; const SPECTATE_NEXT: StringName; const SPECTATE_PREV: StringName
const CHAT_OPEN: StringName; const MENU: StringName; const BACK: StringName; const ROSTER: StringName
const K_POS: StringName; const K_RECT: StringName; const K_CENTER: StringName; const K_RADIUS: StringName; const K_ADD: StringName; const K_ORDER: StringName; const K_DEF_ID: StringName; const K_STEPS: StringName; const K_COUNT: StringName; const K_FROM: StringName; const K_TO: StringName; const K_VEL: StringName; const K_LOG_DELTA: StringName; const K_ANCHOR: StringName; const K_RAD: StringName; const K_VEC: StringName; const K_INDEX: StringName; const K_ENTITY: StringName; const K_ON: StringName; const K_SLOT: StringName; const K_OPEN: StringName; const K_PING: StringName; const K_LANE: StringName; static func all_kinds() -> Array[StringName]

class_name FlightMath extends RefCounted       # pure 06 s3.5 math and feel constants
const PAD_DEAD_ZONE: float; const PAD_GAMMA: float; const TRIGGER_DEAD_ZONE: float; const BRAKE_TRIGGER: float   # 0.15, 1.8, 0.05, 0.5
const YAW_RAMP_S: float; const POWER_KEY_RATE: float; const LEVER_STEP: float                                     # 0.15, 4.0, 0.25
const MOUSE_STICK_TAU_S: float; const MOUSE_STICK_PER_PX: float                                                   # 0.15, 0.005
const TOUCH_DEAD_ZONE: float; const TOUCH_GAMMA: float                                                            # 0.12, 1.6
static func stick(v: Vector2, d0: float, gamma: float) -> Vector2              # radial dead zone then s^gamma
static func trigger(v: float, d0: float) -> float
static func ramp(cur: float, target: float, rate: float, dt: float) -> float

class_name FlightMapper extends RefCounted     # base: one raw PilotInput per tick
var invert_pitch: bool
func sample(_dt: float) -> PilotInput

class_name PadState extends RefCounted         # gamepad snapshot (LS, RS, RT, LT, LB, RB, L3, A, B, X, Y, D-pad Down, barrel_up/down)
static func poll(device: int, store: BindingStore = null) -> PadState                 # store null = defaults (remap.json)
static func with_buttons(base: PadState, held: PackedInt32Array, store: BindingStore = null) -> PadState   # pure: JoyButtons held -> button fields

class_name GamepadFlightMapper extends FlightMapper   # DIRECT: LS roll/pitch, LB/RB yaw ramp 0.15 s, RT thrust, LT > 0.5 BRAKE
var device: int
var poller: Callable                           # test seam: Callable() -> PadState
var bindings: BindingStore                     # remapped buttons; null = defaults (needs app: assign the shared store)
func sample(dt: float) -> PilotInput
func map(st: PadState, dt: float) -> PilotInput   # BOOST (L3), FLIP (Y), RELEASE (D-pad Down) fire one tick per press

class_name KbmState extends RefCounted         # keyboard and mouse snapshot (W S A D Q E Shift Space F R, LMB, RMB, mouse_delta, steer_left/right, barrel_up/down)
static func poll(mouse_delta_px: Vector2, store: BindingStore = null) -> KbmState
static func from_held(held: PackedInt32Array, mouse_delta_px: Vector2, store: BindingStore = null) -> KbmState   # pure: physical keycodes held -> fields

class_name KbmFlightMapper extends FlightMapper       # DIRECT: mouse virtual stick (tau 0.15 s), Q/E and A/D yaw
enum ThrottleMode { POWER_KEY, LEVER }         # POWER_KEY: W ramps 4/s, S = BRAKE; LEVER: W/S +-0.25 sticky, S at 0 = BRAKE
var throttle_mode: ThrottleMode
var poller: Callable                           # test seam: Callable() -> KbmState
var bindings: BindingStore                     # remapped keys; null = defaults (needs app: assign the shared store)
var last_mouse_px: Vector2; var last_roll_key: float; var last_yaw_key: float   # UX-07: last mapped tick, read by MOUSE_AIM (D - A, Q - E)
func add_mouse_motion(rel: Vector2) -> void
func current_thrust() -> float
func sample(dt: float) -> PilotInput
func map(st: KbmState, dt: float) -> PilotInput

class_name GroundMapper extends RefCounted     # UX-48; GROUND for all classes: drive, steer (+ = left), BRAKE, FIRE1, pitch = barrel hold +-1; roll 0
var pad_poller: Callable; var kbm_poller: Callable; var touch_poller: Callable   # test seams -> PadState / KbmState / TouchState
var device: int; var bindings: BindingStore    # null bindings = defaults; needs app: assign the shared store
var orbit: Vector2                             # last sample: mouse px (KBM) or RS (pad); zero on touch
func add_mouse_motion(rel: Vector2) -> void
func reset() -> void                           # router calls it on a mode change: no stale motion or RELEASE edge
func sample_for(kind: int) -> PilotInput       # kind = InputClass.Kind
func map_pad(st: PadState) -> PilotInput; func map_kbm(st: KbmState) -> PilotInput; func map_touch(st: TouchState) -> PilotInput

class_name RtsCameraMapper extends RefCounted  # pure; 06 s3.3 KBM + Gamepad columns -> {&"kind", &"payload"} dicts
const EDGE_DU: float; const WHEEL_LOG_STEP: float; const MMB_ROT_RAD_PER_DU: float; const KEY_ROT_RAD_PER_S: float   # 8 + client-only feel
const PAD_ROT_RAD_PER_S: float; const PAD_TILT_DU_PER_S: float; const PAD_ZOOM_LOG_PER_S: float; const PAD_DEADZONE: float
var viewport_size: Vector2                     # du; zero disables edge pan; View press toggles at its centre (reticle)
func feed(event: InputEvent) -> Array[Dictionary]   # wheel, MMB drag, Tab, H, View, L3, CAM_PAN_VEL on change (zero on release)
func tick(dt: float) -> Array[Dictionary]      # Q/E + RS X rotate, RS Y tilt, RT-LT zoom
func reset() -> void                           # router calls it on a mode change
func release_all() -> Array[Dictionary]        # focus loss: reset, forget the cursor, zero CAM_PAN_VEL if panning

class_name RtsActionMapper extends RefCounted  # UX-71; 06 s3.3 except CAM_* and ROSTER; time = now_ms arguments
const HOLD_MENU_MS: int; const HOLD_PAINT_MS: int; const HOLD_QUICK_FLY_MS: int; const HOLD_WHEEL_MS: int        # 400, 350, 500, 400
const GROUP_HOLD_KEY_MS: int; const GROUP_HOLD_PAD_MS: int; const DOUBLE_MS: int; const DOUBLE_DU: float          # 500, 600, 300, 32
const SLOP_DU: float; const JUMP_REPEAT_MS: int; const PARAMS_PATH: String; const PAD_GROUPS: Array[int]          # 10, 3000, rts.json; D-pad Up Right Down Left
var out: Callable                              # Callable(kind, payload)
var placement_armed: bool; var drawer_focused: bool; var has_selection: bool; var viewport_size: Vector2
func feed(event: InputEvent, now_ms: int) -> bool   # true: Esc / pad B press acted on (router consumes it)
func feed_peek(event: InputEvent) -> bool      # Tab / View / B -> PEEK {on: false} on release of a press made in PEEK; true: B taken
func poll(now_ms: int) -> void                 # hold thresholds, paint circle
func tick_ghost() -> void                      # pad: BUILD_MOVE under the reticle while a stick or trigger moves
func reset() -> void                           # router calls it on a mode change and on focus loss

class_name Gesture extends RefCounted         # one recognised gesture (06 s2.3)
enum Kind { TAP, DOUBLE_TAP, LONG_PRESS, DRAG, FLING, PINCH, TWIST, TWO_FINGER_DRAG, FLICK_UP, FIRE_HOLD }
enum Phase { BEGIN, UPDATE, END }
var kind: Kind; var phase: Phase; var pos: Vector2; var origin: Vector2; var delta: Vector2
var value: float; var vel: Vector2; var held: bool
static func make(k: Kind, ph: Phase, p: Vector2, o: Vector2) -> Gesture

class_name GestureRecognizer extends RefCounted   # time-driven by now_ms arguments; pure
const TAP_SLOP_DU: float; const DOUBLE_TAP_MS: int; const DOUBLE_TAP_DU: float; const LONG_PRESS_MS: int           # 10, 300, 32, 350
const FIRE_HOLD_MS: int; const FLICK_MIN_DU: float; const FLICK_WINDOW_MS: int; const FLICK_MIN_SPEED: float       # 500, 80, 200, 600
const FLING_MIN_SPEED: float; const FLING_WINDOW_MS: int; const MULTI_SLOP_DU: float                              # 300, 100, 12
var stick_zone: Rect2                          # FLICK_UP arms for presses starting inside
var fire_zone: Rect2                           # FIRE_HOLD arms for presses starting inside (no LONG_PRESS there)
func feed(event: InputEvent, now_ms: int) -> Array[Gesture]
func poll(now_ms: int) -> Array[Gesture]
func active_touches() -> int
func reset() -> void

class_name GestureIntents extends RefCounted   # 06 s3.3 touch column
static func rts_intent(g: Gesture) -> Dictionary   # {} or {&"kind": StringName, &"payload": Dictionary}

class_name TouchState extends RefCounted       # InputMap `ux_*` actions snapshot (stick, throttle, boost, brake, flip, fire1, fire2, dock, release, barrel_up, barrel_down)
static func poll() -> TouchState

class_name TouchFlightMapper extends FlightMapper   # stick -> roll/pitch (0.12, 1.6), handle -> thrust, buttons; FLIP one tick
var poller: Callable                           # test seam: Callable() -> TouchState
func queue_flip() -> void                      # FLICK_UP: FLIP for the next sample only
func sample(dt: float) -> PilotInput
func map(st: TouchState, dt: float) -> PilotInput

class_name BindingStore extends RefCounted     # remap/binding_store.gd (UX-09): flight-action bindings, content/ui/remap.json defaults
const KBM: StringName; const PAD: StringName; const UNBOUND: int; const FILE_VERSION: int   # &"kbm" &"pad" -1 1
var path: String                               # user://settings/input_map.cfg
func _init(p_path: String = "") -> void        # empty = path from remap.json; starts at the defaults
func slots() -> int                            # key slots per action (2)
func actions(device: StringName) -> Array[StringName]
func code(device: StringName, action: StringName, slot: int = 0) -> int        # physical keycode (kbm) or JoyButton (pad; slot ignored)
func codes_of(device: StringName, action: StringName) -> PackedInt32Array
func all_codes(device: StringName) -> PackedInt32Array
func bind(device: StringName, action: StringName, slot: int, new_code: int) -> StringName   # applies; returns the OTHER action sharing the code, or &""
func clear(device: StringName, action: StringName, slot: int = 0) -> void
func conflict_of(device: StringName, action: StringName, slot: int = 0) -> StringName   # I12: only actions sharing a mode set
func conflicted(device: StringName) -> Array[StringName]
func set_ids() -> Array[StringName]            # UX-48 append: `flight`, `ground` (remap.json `sets`)
func actions_in_set(device: StringName, set_id: StringName) -> Array[StringName]
func sets_of(device: StringName, action: StringName) -> Array[StringName]
func share_a_set(device: StringName, a: StringName, b: StringName) -> bool
func reset(device: StringName) -> void
func save() -> Error
func load_file() -> Error                      # OK when absent; unknown actions and malformed values ignored

class_name Glyphs extends RefCounted           # remap/glyphs.gd (UX-09): content/ui/glyphs.json joypad-name table and per-set labels
const PATH: String; const UNBOUND: int; const BUTTON_IDS: Dictionary[StringName, int]
static func as_dict(v: Variant) -> Dictionary; static func as_array(v: Variant) -> Array
static func set_for_joy_name(joy_name: String) -> StringName                    # DeviceMonitor.glyphs_for_joy_name delegates here
static func fallback_set() -> StringName; static func set_ids() -> Array[StringName]
static func button_id_of(joy_button: int) -> StringName; static func button_from_id(id: String) -> int
static func unbound_label() -> String; static func pad_label(glyph_set: StringName, joy_button: int) -> String
static func key_from_name(key_name: String) -> int; static func key_label(keycode: int) -> String
static func binding_label(glyph_set: StringName, device: StringName, code: int) -> String
static func set_for_class(kind: int, joy_set: StringName) -> StringName         # no KBM glyphs while a gamepad is active

# assists/: AssistProfile, AssistContext, AssistState, AssistStack, AssistMath, ArcadeSteer, MouseAim, AutoLevel, AimAssist,
# AutoThrottle, CruiseAssist, BombRelease are documented in assists/MODULE.md (UX-07)
```

## Invariants

- I1: classification follows the s2.4 table exactly: touch press/drag, gamepad button press and axis |v| > 0.35,
  mouse button press, mouse motion > 4 du within 100 ms, key press of a bound key (not echo).
- I2: an event with `device == InputEvent.DEVICE_ID_EMULATION` never changes the class (touch events are exempt,
  they are real touches).
- I3: `pilot_input` is emitted at most once per `emit_tick()` and never in MENU, RTS, PLACEMENT or TEXT.
- I4: PEEK emits neutral pitch/yaw/roll and no buttons; thrust is whatever the sampler held.
- I5: boot default: mobile or mobile-web -> TOUCH; `SteamDeck=1` -> GAMEPAD; else POINTER.
- I6: the layout class changes only on a press or after the new class persisted 0.5 s; glyphs switch at once.
- I7: `ranked_tier = min(default_tier(match), default_tier(active))`; offline (-1) uses the active class.
- I8: no KBM glyph set while the active class is GAMEPAD.
- I10: a two-finger gesture locks to exactly one of pinch, twist or two-finger drag (largest travel past 12 du), so a
  two-finger drag never emits PINCH; a second finger cancels every single-finger gesture; touch events with
  `DEVICE_ID_EMULATION` are ignored by the recognizer.
- I11: RTS-mode camera intents come only from `RtsCameraMapper` while the router mode is RTS; in every other mode no
  CAM_* is emitted from keys, mouse or pad, and the flight mappers never read `rts_mapper`. CAM_PAN_VEL from here is
  held deflection |v| <= 1 and is sent again with a zero vector on release; fling vectors (touch) are always larger
  (`GestureRecognizer.FLING_MIN_SPEED` = 300 du/s > 1), which `CameraIntentDriver` relies on to ignore them.
- I12: remaps persist to `user://settings/input_map.cfg` and reload over the defaults; every remappable action belongs to one or more mode sets (`content/ui/remap.json` `sets`: `flight`, read in FLIGHT / TURRET / PEEK, and `ground`, read in GROUND); a code on two actions of one device that share a mode set is flagged (`bind` returns the other action, `conflicted` lists both) and never refused; a code on two actions with no common set is not a conflict; mappers read keys and buttons only through `BindingStore`, so remapped inputs drive the same `PilotInput` bits (R0 B.31 A-154).
- I13: the glyph set follows the device in the same `feed` call that changes the class (no frame of stale glyphs); `Glyphs.set_for_class` never yields `kbm` for GAMEPAD.
- I14: in GROUND every class is sampled by `GroundMapper` only (R0 B.31 A-154): roll 0; no BOOST, FLIP, DOCK, FIRE2; `invert_pitch` not applied; `pitch` is +1 / -1 / 0 from the barrel actions and never from stick Y, mouse Y or RS; the mouse and RS leave as `FREE_LOOK` with `K_VEC`; FLICK_UP queues no FLIP.
- I15: the assist stack (UX-07, `assists/MODULE.md`) runs in FLIGHT and PEEK, after the mapper; in TURRET only its two button gates run (tower pitch / yaw are slew rates); never in GROUND.
- I16 (UX-71): RTS intents come from `RtsCameraMapper` and `RtsActionMapper` in RTS mode only (PEEK: the exit only). While `placement_armed`, LMB / T / RMB / Esc and A / RB / B emit BUILD_* and nothing else, arming drops their pending presses only, and every other binding (X, Y, R3, D-pad, 1-9, R, F, O, G, Space, ...) acts as usual; while `drawer_focused`, pad LB / RB are tabs, A / X / Y / D-pad and Space are left to the GUI. An Esc or B press emits exactly one of BUILD_CANCEL, BACK (drawer), DESELECT (`has_selection`); with none, B emits BACK and Esc emits nothing and stays unhandled (`ui_cancel` is its one back). An acted-on Esc and every gamepad B press that emits something are consumed. Focus loss cancels every pending press with no action and stops a held pan (CAM_PAN_VEL zero). Mouse presses reach RTS only through `_unhandled_input`. A button bit still held from the press that left RTS or PEEK for a flight mode stays off until released. A press dropped by a mode change, focus loss or arming sends no end event: the listener closes its own order radial, ping wheel, box or paint circle and watches focus itself (app: `MatchCommandHost`).
- I9: `input` never reads `SimView` and never imports `ui`; world knowledge arrives through a caller-filled context.

## Intent sources (RTS mode; G = gamepad, reticle = screen centre; touch = `GestureIntents`)

| Kind {payload} | KBM | Gamepad | Touch |
|---|---|---|---|
| CAM_PAN_GRAB {from,to,on} / CAM_PAN_VEL {vel} | WASD, arrows, 8 du edge | LS | drag / fling |
| CAM_ZOOM, CAM_ROTATE, CAM_TILT | wheel; Q/E, MMB X; MMB Y | RT/LT; RS X; RS Y | pinch, twist, two fingers |
| CAM_TIER_TOGGLE {pos} / CAM_HOME | Tab / H | View / L3 | double tap / compass (ui) |
| SELECT {pos,add} | LMB; Shift adds | A | tap; long press adds |
| SELECT_BOX {rect,add,on} / SELECT_PAINT {center,radius,add,on} | LMB drag / - | - / hold A | long press + drag / - |
| SELECT_SAME {pos} / DESELECT {} | double-click / Esc | double A / B | ui |
| ORDER_CONTEXT {pos,add} (add = queue) | RMB; Shift queues | X | tap (app) |
| ORDER_MENU {pos,open} / ORDER {order} | hold RMB, O / V = `follow` | hold X / radial | ui |
| POSSESS {pos} / QUICK_FLY {} | R / F | Y / hold Y | ui |
| JUMP_ALERT {index} (-1 latest, then 1, 2, ...) | Space | RB | feed |
| GROUP_SELECT, GROUP_JUMP, GROUP_ASSIGN {slot 0-based} | 1-9, twice, hold or Ctrl | D-pad, twice, hold | group bar (ui) |
| DRAWER {open,index} or {open,steps} | B / N (index 0 / 1) | LB focus, LB/RB steps | ui |
| BUILD_MOVE {pos}, BUILD_ROTATE {steps}, BUILD_CONFIRM {pos}, BUILD_CANCEL {} | cursor, T, LMB, RMB / Esc | reticle, RB, A, B | ui |
| PING {pos} / PING_WHEEL {open,pos} | G / - | R3 / hold R3 | ui |
| PEEK {on:false} (PEEK mode, on release) | Tab | View, B | MAP (ui) |
| ROSTER {} / MENU {} | P / - | - / Start (then Players) | ui |
| BACK {} (drawer, or B with nothing to take) | Esc (drawer) | B | Android (app) |

Emitted by `ui`, not `input`: BUILD_ARM, PRODUCE, CANCEL_PRODUCE, SET_REPLENISH (drawer Commands). Flight: WING_RADIAL (FIRE hold), FREE_LOOK (GROUND). Unused so far: REQUEST_POSSESS, RELEASE (flight uses the `PilotInput` bit), HANDOVER_ACCEPT, FEED_FILTER, SPECTATE_*, CHAT_OPEN.

## Data owned

The `DeviceMonitor` state (active class, glyph set, pending layout class). `user://settings/input_map.cfg` (BindingStore; defaults `content/ui/remap.json`) and
`content/ui/glyphs.json` (Glyphs).

## Events and performance

Signals (allowed in `input` Nodes): `pilot_input`, `intent`, `input_class_changed`, `glyph_set_changed`; consumes `_input` / `_unhandled_input`.
Per physics tick (30 Hz): one `PilotInput` and one signal emit; per event a type-test chain, O(1) except the bound-key InputMap scan on presses. An RTS event that binds nothing allocates nothing new. Not a sim hot path.

## Test entry points

- Core: `godot/test/unit/input/test_input_class.gd`, `godot/test/unit/input/test_device_monitor.gd`, `godot/test/unit/input/test_input_router.gd`, `godot/test/unit/input/test_intents.gd`
- Router sampling: `godot/test/unit/input/test_input_router_mappers.gd`, `godot/test/unit/input/test_input_router_ground.gd`, `godot/test/unit/input/test_input_router_touch.gd`
- Flight: `godot/test/unit/input/test_flight_math.gd`, `godot/test/unit/input/test_gamepad_flight_mapper.gd`, `godot/test/unit/input/test_kbm_flight_mapper.gd`, `godot/test/unit/input/test_touch_flight_mapper.gd`, `godot/test/unit/input/test_ground_mapper.gd`, `godot/test/unit/input/assists/`
- Touch: `godot/test/unit/input/test_gesture_recognizer.gd`, `godot/test/unit/input/test_gesture_intents.gd`
- RTS (`rts_bindings`: every 06 s3.3 row per class): `godot/test/unit/input/test_rts_camera_mapper.gd`, `godot/test/unit/input/test_rts_bindings.gd`, `godot/test/unit/input/test_rts_action_rules.gd`, `godot/test/unit/app/test_camera_intent_driver.gd`
- Remap: `godot/test/unit/input/remap/test_binding_store.gd`, `godot/test/unit/input/remap/test_binding_sets.gd`, `godot/test/unit/input/remap/test_glyphs.gd`

## How to add X (recipes for the cheapest tier)

- A new intent kind: add the const to `Intents` and to `all_kinds()`, append a row in 06 s2.5, extend `test_intents.gd`.
- A new class-qualifying event: add the branch in `DeviceMonitor.classify`, add a table row test.

## Open items

- Contract question for the Architect: 06 A11Y-06 asks for full remapping (KBM, gamepad, UI navigation). UX-09 covers keys and pad buttons of the flight actions only; mouse buttons (Fire 1 / Fire 2), axes and UI navigation are fixed. Owner of the remaining coverage: UX-38 or a remap-coverage follow-up.
- Assist-stack open items live in `assists/MODULE.md`. Mapper feel constants (`FlightMath`, `RtsCameraMapper`, `RtsActionMapper`) are client-only, not hashed; RTS keys and pad buttons are fixed (`BindingStore` covers the flight and ground sets).
- Gesture intents carry `on` / `open` for begin and end; unit-vs-ground picking (SELECT_SAME on a double tap) is the picking layer's job (UX-20).
- The `ui` touch controls (UX-06) must set `gestures.stick_zone` / `fire_zone` and drive the `ux_*` actions; the actions are
  not yet in `project.godot` (needs the owner of that file, UX-06); unregistered actions read as released.
