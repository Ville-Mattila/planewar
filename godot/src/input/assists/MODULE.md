# input/assists - MODULE.md

Contract for `godot/src/input/assists/**`: the assist stack (UX-07; 06 s2.3, s3.5, s3.6, R0 C3-23). `input/MODULE.md` is near its
300-line cap, so this subsystem has its own file. A change to "Public API" or "Invariants" is a contract change: contract tests
first, same PR (ADR-11); `tools/gen_module_api.py --check` must pass; <= 300 lines (ADR-14).

| Field | Value |
|---|---|
| Responsibility | Pure statics plus `AssistState`: steering mappings (ARCADE, MOUSE_AIM) and the tiered assists (auto-level, aim assist, auto-throttle, cruise, bomb release, DOCK gate) between the mapper and `pilot_input`. World facts arrive through `AssistContext`. |
| Lane owner tier | Sonnet (Opus reviews) |
| May depend on | `core`; `InputClass`, `PilotInput` |
| Must never touch | `SimView`, the sim, `ui`, `camera`, `app`; no Nodes, no signals |
| Status | implemented (UX-07); assists.json numbers reach `AssistProfile` through `build_tuned` (UX-62) |

## Public API

```gdscript
class_name AssistProfile extends RefCounted    # assists/ (UX-07): which assists run; numbers come from a `tuning` snapshot of defs/assists.json (UX-62)
enum Tier { RAW, STANDARD, FULL }               # = InputClass.TIER_*
enum Steer { DIRECT, ARCADE, MOUSE_AIM }
var tier: Tier; var steer: Steer; var auto_level: bool; var auto_dock: bool; var auto_throttle: bool; var cruise: bool
var bomb_release: bool; var aim_assist_deg: float; var aim_assist_k: float; var invert_pitch: bool
var theta_trim_deg: float; var level_delay_s: float; var throttle_gain_mps: float; var throttle_brake_mps: float   # 4, 0.25, 15, 25
var aim_range_m: float; var aim_hold_s: float; var aim_oppose: float   # 800, 0.5, 0.5 (AimAssist)
var cruise_heading_gain: float; var cruise_max_bank_deg: float; var cruise_alt_gain_deg_per_m: float   # 1.0, 30, 0.1
var cruise_max_climb_deg: float; var cruise_yaw_span_deg: float; var cruise_yaw_coord: float   # 15, 10, 0.3
static func build(match_class: int, active_class: int, ranked: bool, prefs: Dictionary) -> AssistProfile   # = build_tuned with default_tuning()
static func build_tuned(match_class: int, active_class: int, ranked: bool, prefs: Dictionary, tuning: Dictionary) -> AssistProfile   # UX-62: tuning = AssistDef.raw snapshot made by app; absent keys fall back to the defaults
static func default_tuning() -> Dictionary   # the 06 s3.6 values in assists.json shape: the only assist literals here
static func theta_trim_for(tuning: Dictionary, ship_id: StringName) -> float   # theta_trim_overrides_deg[ship] else theta_trim_deg

class_name AssistContext extends RefCounted    # filled by `app` from SimView each tick; valid = false passes the input through
var valid: bool; var pos: Vector3; var vel: Vector3; var basis: Basis; var up: Vector3; var agl: float; var max_rates: Vector3
var cruise_speed: float; var muzzle_speed: float; var targets_pos: PackedVector3Array; var targets_vel: PackedVector3Array
var pad_pos: Vector3; var pad_dist: float; var pad_free: bool; var bomb_hit_predicted: bool
var hook_available: bool                       # UX-63: free tow slot + free wreck within salvage_hook_m; app fills it; keeps DOCK without auto_dock (default false)
var secondary_is_bomb: bool                    # the possessed ship's FIRE2 weapon is a bomb; app fills it from the def (default false)

class_name AssistState extends RefCounted      # per-pilot timers and captured cruise targets; the caller fills the first three per tick
var mouse_px: Vector2; var roll_key: float; var yaw_key: float; var aim: Vector3; var neutral_s: float; var fire_s: float
var cruise_on: bool; var cruise_heading: Vector3; var cruise_alt: float; var cruise_use_agl: bool; var cruise_speed_hold: float
func reset() -> void

class_name AssistStack extends RefCounted      # raw -> steer -> thrust -> cruise|auto-level -> aim assist -> bomb release -> DOCK gate
const NEUTRAL_EPS: float                       # 0.05
static func apply(raw: PilotInput, ctx: AssistContext, profile: AssistProfile, state: AssistState, dt: float) -> PilotInput   # mutates and returns raw
static func gate_buttons(raw: PilotInput, ctx: AssistContext, profile: AssistProfile) -> void   # DOCK needs auto_dock or hook_available; FIRE2 -> BombRelease; runs without a valid ctx and in TURRET

class_name AssistMath extends RefCounted       # bank (> 0 right wing down), pitch, heading, signed angle (> 0 left), 06 s6.3 lead
static func bank_angle(b: Basis, n: Vector3) -> float; static func pitch_angle(b: Basis, n: Vector3) -> float
static func heading(b: Basis, n: Vector3) -> Vector3; static func signed_angle(from: Vector3, to: Vector3, n: Vector3) -> float
static func lead_dir(p_s: Vector3, v_s: Vector3, p_t: Vector3, v_t: Vector3, speed: float) -> Vector3

class_name ArcadeSteer extends RefCounted      # pure mapping (P-4): stick x' -> bank target 70 deg, pull into the turn, yaw 0.3 x' (negative = right)
static func apply(stick: Vector2, phi: float, out: PilotInput) -> void

class_name MouseAim extends RefCounted         # pure mapping (P-4): mouse -> world aim vector (0.12 deg/px, pitch +-85 deg), aim -> pitch/yaw/roll
static func rotate_aim(a: Vector3, n: Vector3, mouse_px: Vector2, invert_pitch: bool) -> Vector3
static func steer(a: Vector3, b: Basis, phi: float, roll_key: float, yaw_key: float, out: PilotInput) -> void

class_name AutoLevel extends RefCounted        # roll = -phi/30 deg, pitch law with theta_trim; writes roll and pitch only
static func apply(phi: float, theta: float, v_n: float, trim_rad: float, out: PilotInput) -> void

class_name AimAssist extends RefCounted        # hostiles <= profile.aim_range_m, lead point, smallest error in the cone; FIRE1 held + aim_hold_s; never thrust or buttons
static func pick(ctx: AssistContext, cone_rad: float) -> Vector3   # DEPRECATED wrapper (default range); use pick_within
static func pick_within(ctx: AssistContext, cone_rad: float, range_m: float) -> Vector3                # (e_pitch, e_yaw, e); z < 0 = none
static func apply(ctx: AssistContext, deg: float, k: float, fire_s: float, out: PilotInput) -> void   # DEPRECATED wrapper (default range, hold, oppose); use apply_profile
static func apply_profile(ctx: AssistContext, profile: AssistProfile, fire_s: float, out: PilotInput) -> void   # deg, k, range, hold, oppose from the profile

class_name AutoThrottle extends RefCounted     # one of two thrust writers: thrust = clamp((v* - v_fwd) / 15, 0, 1), BRAKE above 25 m/s over, held BRAKE wins
static func apply(h: float, v_fwd: float, cruise_speed: float, gain_mps: float, brake_mps: float, out: PilotInput) -> void
static func track(v_star: float, v_fwd: float, gain_mps: float, brake_mps: float, out: PilotInput) -> void

class_name CruiseAssist extends RefCounted     # captures heading, speed, altitude (AGL < 300 m else radius) after 0.25 s neutral; writes roll, pitch, yaw
static func capture(st: AssistState, ctx: AssistContext) -> void
static func apply(st: AssistState, ctx: AssistContext, trim_rad: float, out: PilotInput) -> void   # DEPRECATED wrapper (default gains); use apply_profile
static func apply_profile(st: AssistState, ctx: AssistContext, profile: AssistProfile, out: PilotInput) -> void   # gains and trim from the profile

class_name BombRelease extends RefCounted      # FULL only (R0 C3-23): clears FIRE2 (only while `secondary_is_bomb`) unless the predicted impact is within 15 m of an enemy footprint or ground unit
static func apply(hit_predicted: bool, out: PilotInput) -> void
```

## Invariants

- A1: the assist stack (UX-07) is pure statics plus `AssistState`; only `AutoThrottle` and `CruiseAssist` write `thrust`; `BombRelease` only clears FIRE2 and fires on the first held tick the context says the predicted impact is within 15 m of an enemy footprint or ground unit; assists above the profile tier never run (ranked tier = I7); `ArcadeSteer` and `MouseAim` are mappings, not assists (P-4). Yaw leaves in PilotInput sign (+ nose left), the opposite of the 06 s3.5 formulas' nose-right sign.
- A2: with `ctx.valid == false` no steering mapping and no assist writes an axis or thrust, and the two button gates still run: DOCK is stripped unless `profile.auto_dock` or `ctx.hook_available`; FIRE2 is cleared when `profile.bomb_release` (no context = no prediction and an unknown secondary). With a profile at Raw no assist acts (steering mappings still apply). With a valid context, bomb release acts only while `ctx.secondary_is_bomb`; a rocket secondary passes.
- A3: auto-level and cruise engage after `level_delay_s` of neutral input and drop on the first non-neutral tick; auto-level from a 60 deg bank reaches level inside 3 s (`test_auto_level_from_60_degree_bank_within_3_seconds`). In MOUSE_AIM neutral also needs no mouse motion, no A/D/Q/E and `angle(f, aim) <= MouseAim.ROLL_TO_AIM_ALPHA_RAD` (a standing aim offset is input).
- A4: sign conventions: bank > 0 right wing down, pitch + nose up, yaw + nose left, signed heading error > 0 = target to the left.

## Test entry points

- `godot/test/unit/input/assists/test_assist_math.gd`, `test_assist_profile.gd` (ranked `min()`, per-tier sets), `test_steering_assists.gd`
- `godot/test/unit/input/assists/test_thrust_and_fire_assists.gd` (auto-level 60 deg, aim assist, throttle, cruise, bomb release)
- `godot/test/unit/input/assists/test_cruise_flight.gd` (FEAT-36: scripted closed-loop flight holds heading, speed, altitude; recapture; ranked tier rule; touch default)
- `godot/test/unit/input/assists/test_assist_stack.gd` (timing, thrust ownership, bomb release first-tick rule, DOCK gate), `test_router_assists.gd`

## How to add X

- A new assist: a pure static class here, a flag on `AssistProfile.build` gated by tier, one step in `AssistStack.apply`, tests in the two suites above.

## Open items

- UX-62 done: the `defs/assists.json` numbers reach `AssistProfile` as a plain snapshot from `app`. The old `AimAssist.pick/apply` and `CruiseAssist.apply` stay as deprecated wrappers (delete at a major version by ADR); `AssistStack` calls `pick_within`, `apply_profile`.
- Consts that stay (not in assists.json): `ArcadeSteer` MAX_BANK 70 deg, ROLL_SPAN 35 deg, PULL_GAIN 0.6, PULL_BANK 45 deg, YAW_GAIN 0.3; `MouseAim` DEG_PER_PX 0.12, PITCH_LIMIT 85 deg, PITCH_SPAN 15 deg, YAW_SPAN 10 deg, ROLL_SPAN 40 deg, ROLL_TO_AIM_ALPHA 8 deg; `AutoLevel` SPAN 30 deg, SINK_GAIN 0.05, PITCH_LIMIT 0.6; `CruiseAssist` AGL_MODE_M 300, ROLL_SPAN 35 deg; `AssistStack` NEUTRAL_EPS 0.05. Moving them needs new assists.json keys (content lane).
- `bomb_release_assist.radius_m` is in the content hash but `app`'s `BombPredictor.HIT_RADIUS_M` (15, also the sight ring) is still a const.
- `app` (UX-39) fills `AssistContext` (incl. `bomb_hit_predicted` from the 06 s6.3 predictor) and calls `InputRouter.set_assist_profile` / `set_assist_context`.
