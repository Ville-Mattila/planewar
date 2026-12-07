# camera - MODULE.md

Contract for `godot/src/camera/**` (06 s5, 06 s13; UX-10). A change to "Public API" or "Invariants" is a
contract change: update the contract tests first, in the same PR (ADR-11); `tools/gen_module_api.py --check`
must pass; <= 300 lines. Section order follows `docs/templates/MODULE.md.template`. UX-10 lands the pure
math (`CamMath`, `OrbitMath`); UX-13 and UX-11 the RefCounted controllers; the Node rig is under "Open items".

| Field | Value |
|---|---|
| Responsibility | The camera rig: Chase, Tactical and Commander tiers, orbit and chase controllers, transitions, picture-in-picture, near/far policy. UX-10 owns only the static, unit-tested math behind them. Does not read the sim; reads presentation `ViewState`. Does not own input mapping (`input`) or HUD (`ui`). |
| Lane owner tier | Sonnet; Opus for UX-02 and UX-11 |
| May depend on | `core`, `presentation` (`tools/deps.json`) |
| Must never touch | `sim`, `net`, `content` loaders, `ui`, `input`; no hard-coded 6,000 (use `Sphere.PLANET_RADIUS`, D6) |
| Autoloads used | none |
| Status | UX-10 math, UX-13 `OrbitController`, UX-02 spike (S-UX-2) appends and `camera.json` (provisional until UX-59), UX-11 `ChaseController` + `CameraTuning`; UX-14 planned |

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
func set_free_look(yaw01: float, pitch01: float) -> void;  func free_look_offset() -> Vector2
func update(dt: float) -> void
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
- K15: the `ChaseController` camera up turns at most `up_rate_max * dt` per frame (no flip through a loop, K12);
  `reduced_motion` rolls 0 and fixes the FOV at the clamped user base; TURRET and GROUND never roll.
- K16: the camera follows only the pose given to `follow()` (the caller passes `Prediction.render_state(alpha)` or
  the LocalSimView interpolation, R0 C1-07): fed that at 60 fps, per-frame displacement std < 10 % of the mean.
- K17: D0 = the def's `presentation.camera.chase_distance_m` when > 0, else camera.json `chase.distance_m`
  (`chase.ground.distance_m` in GROUND) (R0 A-177); `SPEC_DEFAULTS` equal the recorded `chase` section.

## Data owned

`godot/content/ui/camera.json` (UX-02, R0 A-43): Chase, orbit, transition, near/far and comfort tuning. It carries
`"provisional": true` and a `_doc` naming UX-59 until the reference devices are re-checked. Values that are also
`const` here (CamMath, OrbitMath, OrbitController) equal those consts (`test_camera_json.gd`); the controllers read
the file through `CameraTuning` (`ChaseController` first, UX-11), the math classes take tuned values as arguments
or keep the spec defaults. The camera lane never reads content types: callers pass a def's `PresentationDef.raw`.

## Events emitted / consumed

None for the math. The planned `CameraRig` emits `tier_changed` and `transition_finished` (06 s5.1; signals are
allowed in `camera` Nodes only, never in the static math classes).

## Performance budget

Per frame on the camera path (one camera): `OrbitMath.pose` + `CamMath.crit_damp` well under 10 us each on PC-mid.
UX-02 dev box (`test/perf/camera/bench_camera.gd`): pose 0.48 us, crit_damp 0.43 us, roll_toward 0.64 us; the whole
spike rig (Chase + orbit + transition, real terrain) 16-21 us p50, 33 us p95 per frame. UX-11 `ChaseController`
follow + update on the cradle map in a terrain-hugging run: 14 us p50, 15 us p95 per frame.

## Test entry points

- `godot/test/unit/camera/test_cam_math.gd` (K5, K6, K7, bank, roll, smootherstep)
- `godot/test/unit/camera/test_orbit_controller.gd` (K9 to K11, tilt curve, follow, dive, compass)
- `godot/test/unit/camera/test_orbit_math.gd` (K1 to K4, poles and cube edges, grab pan, zoom and tilt curves)
- `godot/test/unit/camera/test_cam_math_ux02.gd` (K12, K13, look_target)
- `godot/test/unit/camera/test_chase_controller.gd` (arm, stretch, FOV, roll options, free look, aim, turret, ground, K14)
- `godot/test/unit/camera/test_chase_acceptance.gd` (UX-11 acceptance, real Dart: terrain-hugging replay on cradle
  with a no-clearance control, scripted loop, reduced-motion variant, K16 displacement with a raw-tick control)
- `godot/test/unit/camera/test_camera_tuning.gd` (K17, A-43 defaults, fixture def with and without the camera block)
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

- UX-14 `TransitionPlayer` and `NearFarPolicy` (RefCounted) consume this math and read `camera.json` through
  `CameraTuning` (R0 A-43). Port from the UX-02 spike rig (`godot/test/golden/camera/sux2_transition.gd`): the
  carried-frame orientation slerp with a per-move hemisphere, jumps timed by the focus arc, the `turn_rate_max_dps`
  duration floor, and the death cam (`chase.death`). UX-11 ported the Chase half (`ChaseController`; the spike's
  `sux2_chase.gd` is deleted and `Sux2Rig` drives the production controller).
- UX-60 wires `ChaseController` into the match controller: `follow()` every `_process` frame with the possessed
  entity's render pose, `set_ship(def.v_cruise, def.v_dive_max, def.presentation.raw)` and `set_mode` on possess.
- UX-59 re-checks `camera.json` on the devices after TA-25 and removes `provisional`.
- `content/ui/*.json` needs no schema (03 s9.4 covers `content/defs/`).
