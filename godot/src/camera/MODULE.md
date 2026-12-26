# camera - MODULE.md

Contract for `godot/src/camera/**` (06 s5, 06 s13; UX-10). A change to "Public API" or "Invariants" is a
contract change: update the contract tests first, in the same PR (ADR-11); `tools/gen_module_api.py --check`
must pass; <= 300 lines. Section order follows `docs/templates/MODULE.md.template`. UX-10 lands the pure
math (`CamMath`, `OrbitMath`); UX-13, UX-11 and UX-14 the RefCounted controllers and players; the Node rig is under "Open items".

| Field | Value |
|---|---|
| Responsibility | The camera rig: Chase, Tactical and Commander tiers, orbit and chase controllers, transitions, picture-in-picture, near/far policy. UX-10 owns only the static, unit-tested math behind them. Does not read the sim; reads presentation `ViewState`. Does not own input mapping (`input`) or HUD (`ui`). |
| Lane owner tier | Sonnet; Opus for UX-02 and UX-11 |
| May depend on | `core`, `presentation` (`tools/deps.json`) |
| Must never touch | `sim`, `net`, `content` loaders, `ui`, `input`; no hard-coded 6,000 (use `Sphere.PLANET_RADIUS`, D6) |
| Autoloads used | none |
| Status | UX-10 math, UX-13 `OrbitController`, UX-02 spike (S-UX-2) appends and `camera.json` (provisional until UX-59), UX-11 `ChaseController` + `CameraTuning`, UX-14 `TransitionPlayer`, `NearFarPolicy`, `DeathCam`, UX-15 `PipCamera` + `PipPolicy` |

## Public API

Anything not listed is private (prefix `_`). Formulas: 06 s5.2 to s5.5. Basis convention (03): `f = -basis.z`,
`u = basis.y`, `r = basis.x`. Constants will move to `godot/content/ui/camera.json` when UX-02 records them.

```gdscript
class_name CamMath                    # all static; chase, transition and near/far math
const NEAR_BASE: float; const NEAR_PER_M: float; const NEAR_MAX: float          # 0.3, 0.004, 20 (R0 C2-28)
const NEAR_ALT_MIN: float; const NEAR_ALT_A0: float; const NEAR_ALT_SPAN: float; const NEAR_ALT_RISE: float
const FAR_PLANE: float                                                           # 40,000 m (ADR-02)
static func crit_damp(x: Vector3, v: Vector3, target: Vector3, omega: float, dt: float) -> PackedVector3Array   # [pos, vel]
static func crit_damp_f(x: float, v: float, target: float, omega: float, dt: float) -> Vector2                  # (pos, vel)
static func bank_angle(b: Basis, n: Vector3) -> float                            # > 0 = right wing down
static func perp(x: Vector3, d: Vector3) -> Vector3
static func smootherstep(t: float) -> float
static func vertical_weight(d: Vector3, n: Vector3) -> float
static func up_reference(d: Vector3, n: Vector3, u: Vector3) -> Vector3
static func roll_target(phi: float, k_roll: float) -> float
static func view_basis(d: Vector3, u_cam: Vector3) -> Basis
static func near_plane(h_cam: float) -> float                                    # default policy: clamp(0.3 + 0.004 h, 0.3, 20)
static func near_plane_orbit_alt(a_g: float) -> float                            # named alternative orbit_alt
static func near_lerp(n0: float, n1: float, s: float) -> float                   # interpolates ln(near)
const HOP_K: float; const HOP_FLOOR_M: float                                    # 0.5, 2 m (06 s5.4); UX-02
static func look_target(f: Vector3, v: Vector3, v_min: float, lead: float) -> Vector3   # d* (06 s5.2)
static func roll_toward(u: Vector3, target: Vector3, d: Vector3, max_step: float, prefer: float) -> Vector3   # anti-flip up slew (K12)
static func hop_height(h0: float, h1: float, gamma: float, s: float, hop_k: float = HOP_K) -> float   # hg(s), >= HOP_FLOOR_M
static func geodesic_axis(c0: Vector3, c1: Vector3, hint: Vector3) -> Vector3   # antipode-safe great-circle axis (K13)

class_name OrbitMath                  # all static; Tactical / Commander orbit on the sphere
const A_FLOOR: float; const A_CLEARANCE: float; const A_MAX: float; const TACTICAL_A_MAX: float
const THETA_BASE_DEG: float; const THETA_RISE_DEG: float; const THETA_MIN_DEG: float; const THETA_MAX_DEG: float
const Z_RISE_LO: float; const Z_RISE_HI: float; const Z_DELTA_FADE_HI: float
const DELTA_MIN_DEG: float; const DELTA_MAX_DEG: float; const PAN_SPEED_PER_M: float
static func altitude_min(g_f: float) -> float
static func zoom_z(a: float) -> float;  static func altitude_of_z(z: float) -> float
static func is_tactical(a: float) -> bool
static func theta_of(z: float, delta_deg: float) -> float                        # radians
static func solve_distance(f_len: float, theta: float, a: float) -> float        # closed-form D, |F + D w| = R + A
static func pose(d_f: Vector3, h: Vector3, f_len: float, a: float, theta: float) -> Transform3D
static func transport_heading(h: Vector3, d_old: Vector3, d_new: Vector3) -> Vector3
static func north_heading(d: Vector3) -> Vector3
static func heading_error(a: Vector3, b: Vector3, d: Vector3) -> float
static func ray_sphere_point(origin: Vector3, dir: Vector3, radius: float) -> Vector3
static func grab_pan(d_f: Vector3, h: Vector3, g0: Vector3, g1: Vector3) -> PackedVector3Array   # [d_f', h']
static func pan_speed(a: float, g_f: float) -> float

class_name OrbitController extends RefCounted   # UX-13; time-stepped orbit state machine, no Nodes/signals
enum HeadingMode { FREE, NORTH_UP }
const TAU_ZOOM: float; const TAU_FLING: float; const FLING_STOP: float; const FLING_MAX_AGE: float; const FLING_BLEND: float
const TAU_NORTH: float; const POLAR_CAP_DEG: float; const RESUME_ERR_DEG: float; const COMPASS_TIME: float
const TAU_FOLLOW: float; const ZOOM_SETTLE_LN: float; const HOME_ALTITUDE: float; const DIVE_ALTITUDE: float; const DIVE_TIME: float
var d_f: Vector3; var h: Vector3; var ground_h: float; var mode: HeadingMode; var delta_deg: float
func _init(start_dir: Vector3 = Vector3.RIGHT, altitude_m: float = HOME_ALTITUDE) -> void
func set_focus(dir: Vector3, heading: Vector3, altitude_m: float) -> void       # hard set, clears motion
func altitude() -> float;  func zoom_level() -> float;  func is_tactical() -> bool
func is_following() -> bool;  func is_flinging() -> bool;  func is_north_suspended() -> bool
func focus_length() -> float;  func pose() -> Transform3D
func grab_begin(ray_origin: Vector3, ray_dir: Vector3) -> void                  # rays are cast from the current pose()
func grab_move(ray_origin: Vector3, ray_dir: Vector3, dt: float) -> void
func grab_end() -> void                                                         # starts fling if still moving
func pan_velocity(vec: Vector2, dt: float) -> void                              # x right, y up the screen
func zoom(log_delta: float, anchor_origin: Vector3 = Vector3.ZERO, anchor_dir: Vector3 = Vector3.ZERO) -> void   # > 0 zooms in
func tilt(d_deg: float) -> void;  func rotate_heading(rad: float) -> void       # rotate leaves NORTH_UP
func set_heading_mode(m: HeadingMode) -> void;  func compass_tap(core_dir: Vector3) -> void
func follow(dir: Vector3, on: bool = true) -> void;  func dive_to_build() -> void;  func home(core_dir: Vector3) -> void
func update(dt: float) -> void

class_name CameraTuning extends RefCounted     # UX-11; reader of content/ui/camera.json (R0 A-43), no ContentDB
const PATH: String
var data: Dictionary
static func load_file(path: String = PATH) -> CameraTuning;  static func from_dict(d: Dictionary) -> CameraTuning
func section(name: String) -> Dictionary                                        # "chase" or nested "chase/turret"
func num(sec: String, key: String, fallback: float) -> float
static func as_num(d: Dictionary, key: String, fallback: float) -> float
static func as_flag(d: Dictionary, key: String, fallback: bool) -> bool
static func chase_distance(presentation: Dictionary, fallback: float) -> float   # A-177 D0 (K17)

class_name ChaseController extends RefCounted  # UX-11; 06 s5.2, time-stepped, no Nodes/signals/sim reads
enum Mode { FLIGHT, TURRET, GROUND }
const SPEC_DEFAULTS: Dictionary                                                 # 06 s5.2 values = camera.json chase
var mode: Mode; var xform: Transform3D; var fov: float; var hover_w: float      # outputs after update()
var ground_radius: Callable                                                     # (dir) -> ground distance from centre
var s_user: float; var fov_user_deg: float; var roll_follow: float; var free_roll: bool; var reduced_motion: bool
var up_rate_max: float; var roll_fade_by_vertical: bool                         # camera.json; tests may override
func _init(tuning: CameraTuning = null) -> void;  func configure(tuning: CameraTuning) -> void
func set_ship(v_cruise: float, v_dive: float, presentation: Dictionary = {}) -> void   # PresentationDef.raw
func chase_distance() -> float;  func set_mode(m: Mode) -> void;  func reset() -> void
func follow(p: Vector3, fwd: Vector3, up: Vector3, v: Vector3, boosting: bool = false) -> void   # render pose
func set_aim(dir: Vector3) -> void                                              # MOUSE_AIM d* = a; ZERO clears
func set_structures(base: PackedVector3Array, size: PackedVector2Array) -> void # K24, see StructureClearance
func set_free_look(yaw01: float, pitch01: float) -> void;  func free_look_offset() -> Vector2
func update(dt: float) -> void

class_name StructureClearance extends RefCounted   # UX-59; keeps the Chase camera out of structure meshes (K24)
const SPEC_DEFAULTS: Dictionary                                                 # = camera.json chase.structure
var clearance_m: float; var blend_ratio: float; var flight_shift_mps: float
func configure(tuning: CameraTuning) -> void
func set_structures(base: PackedVector3Array, size: PackedVector2Array) -> void # mesh origin; (circumradius, roof height) m
func lift(cam: Vector3) -> float                                                # metres out along the radial, 0 away from all
func dodge(cam: Vector3, v: Vector3) -> Vector3                                 # normal flight: the shortest way out, ahead of v

class_name NearFarPolicy extends RefCounted    # UX-14; 06 s5.5, replaceable (S-WORLD-1 may subclass `planes`)
enum Kind { DEFAULT, ORBIT_ALT }
const TIER_ANY: int                                                             # -1: the caller blends tiers
var kind: Kind; var near_base: float; var near_per_m: float; var near_max: float; var far_m: float   # camera.json near_far
func _init(tuning: CameraTuning = null) -> void;  func configure(tuning: CameraTuning) -> void
func planes(_tier: int, agl: float) -> Vector2                                  # (near, far); DEFAULT = 03 formula
func near(agl: float) -> float

class_name TransitionPlayer extends RefCounted  # UX-14; 06 s5.4, time-stepped, endpoints passed every frame
enum Kind { POSSESS, RELEASE, PEEK_ON, PEEK_OFF, JUMP, SNAP, REVERSE }          # REVERSE = rejected possess
const SPEC_DEFAULTS: Dictionary;  const SETTLE_RAD: float
var kind: Kind; var duration: float; var elapsed: float; var reduced: bool; var gamma: float; var duration_arc: float
var turn: float; var xform: Transform3D; var fov: float; var near: float; var fade: float      # outputs after step()
var ground_radius: Callable; var near_far: NearFarPolicy; var possess_turn_floor: bool        # R0 A-177-a, default off
var turn_floor_on: bool; var rate_limit_on: bool; var world_slerp: bool; var orientation_rate_max_dps: float   # tests flip these
func _init(tuning: CameraTuning = null) -> void;  func configure(tuning: CameraTuning) -> void
func is_active() -> bool;  func progress() -> float
func duration_for(k: Kind, arc: float) -> float;  func turn_floor(k: Kind, turn_rad: float) -> float
func start(k: Kind, from: Transform3D, to: Transform3D, arc: float = -1.0) -> void   # arc = focus arc for JUMP
func reverse(from: Transform3D, to: Transform3D) -> void                        # rejected possess plays back, no toast here
func step(dt: float, from: Transform3D, to: Transform3D, fov0: float, fov1: float) -> void
static func ease_of(k: Kind, u: float) -> float

class_name DeathCam extends RefCounted         # UX-14; 06 s5.2: freeze on the wreck, orbit, then the chooser (06 s7.6)
const SPEC_DEATH: Dictionary                                                    # = camera.json chase.death
var xform: Transform3D; var reduced_motion: bool; var ground_radius: Callable
func _init(tuning: CameraTuning = null) -> void;  func configure(tuning: CameraTuning) -> void
func begin(wreck: Vector3, cam: Transform3D) -> void                            # cam = last Chase pose (continuous start)
func update(dt: float) -> void;  func end() -> void
func is_active() -> bool;  func is_done() -> bool                               # done = hold_s elapsed: show the chooser
func orbit_m() -> float;  func hold_s() -> float;  func orbit_rate() -> float   # rad/s

class_name PipCamera extends RefCounted        # UX-15; 06 s5.6 picture-in-picture camera state, time-stepped, no Nodes
enum Target { HOME, LAST_ALERT, PINNED }
const SPEC_DEFAULTS: Dictionary                                                 # = camera.json pip numbers
var target: Target; var reduced_motion: bool; var altitude_m: float; var theta_deg: float; var alert_s: float
var flash_hz: float; var flash_s: float; var flash_priority_max: int; var cell_radius_m: float
func _init(tuning: CameraTuning = null) -> void;  func configure(tuning: CameraTuning) -> void
func set_home(pos: Vector3) -> void;  func pin(pos: Vector3) -> void;  func has_pinned() -> bool            # pin(ZERO) unpins
func show_alert(pos: Vector3, seconds: float = 0.0) -> void;  func alert_remaining() -> float             # LAST_ALERT for seconds (0 = alert_s), then back
func cycle() -> Target                                                          # Chase tap: HOME -> LAST_ALERT -> PINNED, skipping what is not set
func focus_dir() -> Vector3;  func covers(pos: Vector3) -> bool;  func on_alert(pos: Vector3, priority: int) -> bool   # true = border flash armed
func update(dt: float) -> void;  func is_flashing() -> bool;  func flash_lit() -> bool
func pose(ground_h: float = 0.0) -> Transform3D                                 # OrbitMath.pose at altitude_m / theta_deg, north-up

class_name PipPolicy extends RefCounted        # UX-15; 3D SubViewport or 2D schematic, with the latched fallbacks
enum Mode { RENDER_3D, SCHEMATIC };  enum Why { NONE, TIER, WEB_MOBILE, SETTING, SLOW_MAIN, OVER_BUDGET }
var tier_id: StringName; var px: Vector2i; var every_frames: int; var render_hz: float; var schematic_hz: float; var slow_s: float; var miss_factor: float
var lod_bias: float; var draw_calls_pc: int; var draw_calls_mobile: int; var over_budget_frames: int; var mobile: bool; var web_mobile: bool; var force_2d: bool
func configure(tuning: CameraTuning, id: StringName, p_mobile: bool, p_web_mobile: bool) -> void
func budget() -> int;  func why() -> Why;  func mode() -> Mode;  func panel_du(compact: bool) -> Vector2
func feed_frame(dt: float, target_fps: int) -> void                             # slow_s of frames over miss_factor / target_fps latches SCHEMATIC
func feed_draw_calls(calls: int) -> void                                        # over_budget_frames in a row over budget() latches SCHEMATIC
func render_due(dt: float) -> bool;  func schematic_due(dt: float) -> bool
```

## Invariants

- K1: `OrbitMath.solve_distance` agrees with an iterative solve of `|F + D w| = R + A` to < 1 mm; the
  camera sits at `R + A` from the moon centre (`pose().origin.length()`).
- K2: `OrbitMath.pose` has an orthonormal basis (columns `x_cam, y_cam, z_cam`, determinant +1) for every
  unit `dF`, unit tangent `h` and `theta` in [25, 90] deg, including both poles and the cube edges and corners.
- K3: a 1 deg sweep of the focus across a pole, transporting `h` with `transport_heading`, never produces NaN
  and no frame-to-frame heading step above 2 deg.
- K4: `transport_heading` returns a unit vector tangent at `d_new`; identity when `d_old == d_new`; matches `Sphere.transport`.
- K5: `crit_damp` is exact for any `dt` (one step of `dt` equals two of `dt / 2`), converges and never
  overshoots a target approached from rest.
- K6: `near_plane(h)` = `clamp(0.3 + 0.004 h, 0.3, 20)` (R0 C2-28), continuous and monotonic;
  `near_plane_orbit_alt` is only the named alternative; far is 40,000 m.
- K7: `up_reference` and `view_basis` never return NaN, even for degenerate (parallel) inputs.
- K9: `OrbitController` grab keeps the grabbed ground point under the finger within 2 du (0.002 rad at 1080 p);
  anchored zoom keeps the anchor ground point fixed every frame while the altitude settles.
- K10: NORTH_UP never spins at a pole crossing: no frame-to-frame heading step above 2 deg; slewing is suspended
  inside the polar cap and after it until the error is < 100 deg or the compass is tapped. Never NaN.
- K11: fling decays with tau 0.35 s and stops below 0.002 rad/s; any grab, velocity pan or zoom dive cancels follow/fling as specified.
- K8: no function hard-codes the planet radius; `R` is `Sphere.PLANET_RADIUS`.
- K12: `roll_toward` returns a unit vector perpendicular to `d`, never turns more than `max_step`, and turns a
  (nearly) reversed target in the direction of `prefer`, so a 180 deg jump of the head-up reference is a roll at
  the capped rate, never a one-frame flip (UX-02: loops, inverted flight). Never NaN.
- K13: `geodesic_axis` is a unit axis carrying `c0` to `c1` by `c0.angle_to(c1)`; for antipodal or equal input it is
  perpendicular to `c0` and leans toward `hint`. `hop_height` is exact at s = 0 and 1 for heights >= `HOP_FLOOR_M`
  (ln-space between), adds `4 s (1 - s) max(0, hop_k R gamma - max(h0, h1))` and never returns less than
  `HOP_FLOOR_M`.

- K14: `ChaseController` never leaves the camera below `clearance_m` above `ground_radius` (the arm is clipped to the
  farthest clear sample, >= `clearance_min_frac`, then lifted along its radial); never NaN, orthonormal basis.
- K24: obstacles given to `set_structures` (a whole structure mesh, or the tower block of a pad structure, measured by
  the caller). Under the roof rule (hover view and `frame_hold_s` after it, GROUND, TURRET) the camera over one is above
  its roof by `clearance_m`, the lift fading over `blend_ratio` x the height still missing. In other flight it moves only
  as far as the mesh needs (sideways past a wall, else over the roof; nothing outside the wall) and at most
  `flight_shift_mps`, starting early; a hard turn into a building may put it inside for a moment. The same limit (plus
  2 x the unit's speed under the roof rule) eases a structure that appears or goes. A moved camera turns with the
  followed pose, which keeps its place on screen (not necessarily visible past a roof edge; TURRET keeps the aim).
- K25: in the hover view and for `chase.frame_hold_s` after it, the followed ship is at most `chase.frame_max_deg` off
  the view centre (take-off: the spring lags the swing from the hover view to the climb). Ordinary flight is unchanged.
- K15: the `ChaseController` camera up turns at most `up_rate_max * dt` per frame (no flip through a loop, K12);
  `reduced_motion` rolls 0 and fixes the FOV at the clamped user base; TURRET and GROUND never roll.
- K16: the camera follows only the pose given to `follow()` (the caller passes `Prediction.render_state(alpha)` or
  the LocalSimView interpolation, R0 C1-07): fed that at 60 fps, per-frame displacement std < 10 % of the mean.
- K17: D0 = the def's `presentation.camera.chase_distance_m` when > 0, else camera.json `chase.distance_m`
  (`chase.ground.distance_m` in GROUND) (R0 A-177); `SPEC_DEFAULTS` equal the recorded `chase` section.
- K18: `TransitionPlayer` lasts `possess_s` / `release_s` / `peek_s` / `snap_s` / the jump formula (focus arc, max `jump_max_s`)
  within one 60 fps frame; every kind but POSSESS and REVERSE lasts at least the `turn_rate_max_dps` floor; POSSESS is
  0.5 s unless `possess_turn_floor` (default off, R0 A-177-a), then floored and clamped to `possess_max_s`; reduced
  motion is `reduced_motion_s` (0.2 s) with the black fade and a cut at the midpoint, never a floor.
- K19: endpoints are exact (start = `from`, end = `to` live that frame); the near plane is `NearFarPolicy` of each
  endpoint's height, interpolated in ln, so it never jumps; far is `far_m`. `NearFarPolicy` DEFAULT is
  `clamp(0.3 + 0.004 h, 0.3, 20)`; ORBIT_ALT is the named alternative only.
- K20: the combined orientation rate of a move never exceeds `max(orientation_rate_max_dps, own peak + (orientation_rate_max_dps
  - turn_rate_max_dps))`: a compass slew (450 deg/s) under a snap at a 180 deg heading error stays <= 600 deg/s; a move
  trailing its target keeps running (at most `rate_settle_max_s`). `reverse()` plays the REVERSE kind in the time the
  move had run (`reverse_min_s` .. that possess move's own duration; only on an active POSSESS) and ends exactly on the pose the move left.
- K21: `DeathCam` looks at the wreck every frame, orbits at `chase.death.orbit_m` and `orbit_dps` (0 in reduced motion),
  `is_done()` after `hold_s`, stays `clearance_m` above the ground, starts continuous with the given Chase pose and turns
  its up at most `up_rate_max_dps`. Nothing in this lane gates input on the end of a transition (01 s4.4, R0 A-177).
- K22: `PipCamera` returns to the previous target `alert_s` (10) after an alert, `cycle()` visits only targets that are set, the
  border flashes `flash_hz` (2) for `flash_s` (3) only for a priority <= `flash_priority_max` (1) alert within `cell_radius_m` of
  the focus (lit steadily in reduced motion), and `pose()` is the orbit pose at `altitude_m` / `theta_deg` over the focus.
- K23: `PipPolicy` is SCHEMATIC for the LOW tier, web-mobile, an unknown tier and `force_2d` (`pip_2d`, battery saver); HIGH renders
  every 3rd frame at 320x180, MEDIUM at 10 Hz and 256x144; `slow_s` (3) of frames over `miss_factor` x the tier's frame time or
  `over_budget_frames` (30) in a row over 150 (PC) / 60 (mobile) draw calls latch SCHEMATIC for the match.

## Data owned

`godot/content/ui/camera.json` (UX-02, R0 A-43): Chase, orbit, transition, near/far and comfort tuning. It carries
`"provisional": true` and a `_doc` naming UX-59 until the reference devices are re-checked. Values that are also
`const` here (CamMath, OrbitMath, OrbitController) equal those consts (`test_camera_json.gd`); the controllers read
the file through `CameraTuning` (`ChaseController` UX-11; `TransitionPlayer`, `NearFarPolicy`, `DeathCam` UX-14), the math classes take tuned values as arguments
or keep the spec defaults. The camera lane never reads content types: callers pass a def's `PresentationDef.raw`.

## Events emitted / consumed

None for the math, players and controllers (UX-14 `TransitionPlayer` has no signals: the rig reads `is_active()`). The planned `CameraRig` emits `tier_changed` and `transition_finished` (06 s5.1; signals are
allowed in `camera` Nodes only, never in the static math classes).

## Performance budget

Per frame on the camera path (one camera): `OrbitMath.pose` + `CamMath.crit_damp` well under 10 us each on PC-mid.
UX-02 dev box (`test/perf/camera/bench_camera.gd`): pose 0.48 us, crit_damp 0.43 us, roll_toward 0.64 us; the whole
spike rig (Chase + orbit + transition, real terrain) 16-21 us p50, 33 us p95 per frame. UX-11 `ChaseController`
follow + update on the cradle map in a terrain-hugging run: 14 us p50, 15 us p95 per frame. UX-14 `TransitionPlayer.step`
is the transition share of the rig figure above (same code as the spike, one extra quaternion slerp for the rate cap); `DeathCam.update` is one crit_damp and one view basis per frame.

## Test entry points

- `godot/test/unit/camera/test_cam_math.gd` (K5, K6, K7, bank, roll, smootherstep)
- `godot/test/unit/camera/test_orbit_controller.gd` (K9 to K11, tilt curve, follow, dive, compass)
- `godot/test/unit/camera/test_orbit_math.gd` (K1 to K4, poles and cube edges, grab pan, zoom and tilt curves)
- `godot/test/unit/camera/test_cam_math_ux02.gd` (K12, K13, look_target)
- `godot/test/unit/camera/test_pip_camera.gd` (K22), `test_pip_policy.gd` (K23); the PiP panel and its draw-call fallback are in the ui hud lane (U18, `test_pip_view.gd`)
- `godot/test/unit/camera/test_chase_controller.gd` (arm, stretch, FOV, roll options, free look, aim, turret, ground, K14)
- `godot/test/unit/camera/test_chase_acceptance.gd` (UX-11 acceptance, real Dart: terrain-hugging replay on cradle
  with a no-clearance control, scripted loop, reduced-motion variant, K16 displacement with a raw-tick control)
- `godot/test/unit/camera/test_structure_clearance.gd` (K24: the pad tower blocks and the bays against the measured meshes)
- `godot/test/unit/camera/test_camera_tuning.gd` (K17, A-43 defaults, fixture def with and without the camera block)
- `godot/test/unit/camera/test_transition_player.gd` (K18 to K20 on synthetic poses), `test_near_far_policy.gd` (K19),
  `test_death_cam.gd` (K21), `test_transition_rig.gd` (compass tap during a snap, rejected possess, input not gated)
- UX-02 S-UX-2 acceptance in `godot/test/unit/camera/` on the spike rig (`godot/test/golden/camera/sux2_*.gd`, not
  shipped; Chase = `ChaseController` since UX-11):
  `test_sux2_chase.gd` (loop, inverted, split-S, barrel roll, pole crossing, hover gate, clearance, uncapped control),
  `test_sux2_orbit_sweep.gd` (1 deg pole sweeps), `test_sux2_transitions.gd` (every 06 s5.4 transition),
  `test_camera_json.gd`; flyable rating scene `godot/test/golden/camera/sux2_scene.tscn`.

## How to add X (recipes for the cheapest tier)

- A new camera formula: add a `static func` to `CamMath` or `OrbitMath`, list the signature above, add a test row,
  run `gen_module_api.py --check`. Keep each file <= 400 lines.
- A new tuning constant: spec default as `const`, then move to `camera.json` with the UX-02 record.

## Open items

- UX-14 landed the three classes above; the Node `CameraRig` (06 s5.1) that owns them, shows the "Piloted by Aino" reason toast on
  `reverse()` and emits `transition_finished` is a later task. The spike rig `Sux2Rig` drives the production player.
- UX-60 wires `ChaseController` into the match controller: `follow()` every `_process` frame with the possessed
  entity's render pose, `set_ship(def.v_cruise, def.v_dive_max, def.presentation.raw)` and `set_mode` on possess.
- UX-59 re-checks `camera.json` on the devices after TA-25 and removes `provisional`.
- `content/ui/*.json` needs no schema (03 s9.4 covers `content/defs/`).
