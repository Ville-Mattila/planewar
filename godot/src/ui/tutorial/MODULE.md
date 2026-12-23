# ui/tutorial - MODULE.md

Contract for `godot/src/ui/tutorial/**` (06 s12 onboarding, UX-36; sub-module of `ui`, see `../MODULE.md`). A change to
"Public API" or "Invariants" is a contract change: update the contract tests first, in the same PR.

| Field | Value |
|---|---|
| Responsibility | The M1-M3 prompt beats, idle escalation, per-class prompt text, the prompt card and the onboarding funnel records. Does not run missions (`campaign`), script them (GD-30) or send analytics (`platform`, NET-40). |
| May depend on | `core`, `content`, `input` (`InputClass`, `Glyphs`, `BindingStore`), `ui`; sim types `SimEvent`, `SimView` |
| Lane owner tier | Sonnet |

## Public API

```gdscript
class_name OnboardingBeats extends RefCounted             # pure statics over content/ui/onboarding.json
const PATH: String
static func data() -> Dictionary; static func num(key: String) -> float; static func text_of(key: String) -> String
static func mission_ids() -> Array[StringName]; static func steps(mission: StringName) -> Array[OnboardingStep]
static func objectives(mission: StringName) -> Array[Dictionary]; static func anchor(name: StringName) -> Vector2
class_name OnboardingStep extends RefCounted
var id: StringName; var done_on: StringName; var icon: String; var anchor: StringName; var count: int; var total: int; var pitch_probe: bool; var needs_tower: bool
static func from_dict(d: Dictionary) -> OnboardingStep;  func objective_id() -> StringName
class_name OnboardingPrompter extends RefCounted
signal changed
enum Level { NONE, PULSE, ARROW, SKIP }
const STEP_EVENT: String; const MISSION_EVENT: String
var mission: StringName; var input_kind: int; var note: StringName
func _init(p_mission: StringName, sink: FunnelSink, p_input_kind: int) -> void
func start() -> void;  func advance(delta_s: float) -> void;  func set_input_class(kind: int) -> void
func notify(name: StringName) -> void                     # transient: "client:alert_jump", "event:*"
func on_pitch(value: float) -> bool                       # true: the host switches invert pitch on
func objective_progress(id: StringName, ratio: float) -> void;  func objective_done(id: StringName) -> void
func hold_skip(pressed: bool) -> void;  func skip() -> bool;  func finish(result: String) -> void
func current() -> OnboardingStep;  func shown() -> OnboardingStep;  func level() -> Level;  func have() -> int
class_name OnboardingText extends RefCounted
static func class_suffix(kind: int) -> String; static func key(mission: StringName, step_id: StringName, kind: int) -> StringName
static func prompt(mission: StringName, step: OnboardingStep, have: int, kind: int, glyph_set: StringName, store: BindingStore) -> String
static func binding_label(kind: int, glyph_set: StringName, store: BindingStore, action: StringName) -> String
static func skip_text(kind: int, glyph_set: StringName) -> String; static func skip_button() -> int
class_name OnboardingSignals extends RefCounted
const KIND_STRUCTURE: int
static func from_events(events: Array[SimEvent], view: SimView, slot: int) -> Array[StringName]
static func feed(prompter: OnboardingPrompter, events: Array[SimEvent], view: SimView, slot: int) -> void
class_name OnboardingPromptView extends Control           # scenes/ui/onboarding_prompt.tscn
var store: BindingStore; var glyph_set: StringName; var reduced_motion: bool
func note_text() -> String;  func pulse_alpha(clock_s: float, level: OnboardingPrompter.Level) -> float
func bind(prompter: OnboardingPrompter) -> void;  func set_anchor_point(anchor: StringName, at: Vector2) -> void
func anchor_point(anchor: StringName) -> Vector2;  func text() -> String;  func skip_button() -> Button
static func card_rect(view_size: Vector2) -> Rect2; static func skip_rect(view_size: Vector2) -> Rect2; static func font_size() -> int
class_name FunnelSink extends RefCounted                  # base: drops
func record(_event: Dictionary) -> void
class_name FunnelLog extends FunnelSink                   # in memory, only while permitted (default false)
var permitted: bool
func record(event: Dictionary) -> void;  func events() -> Array[Dictionary];  func drain() -> Array[Dictionary]
```

## Invariants

- O1: escalation per step, counted from the step start or its last progress: `pulse_s` 20 (icon pulses), `arrow_s` 45 (arrow; ghost hand on touch; both and the pulse are static with `reduced_motion`), `skip_s` 90 ("Skip this step"). `skip()` works only at SKIP.
- O2: every step has touch, gamepad and pointer text (`ui.onboarding.<mission>.<step>.<class>`), at most 12 words, icon first. `climb` gives no direction (it is the invert probe). Pad buttons are written `{pad:<id>}` or `{btn:<action>}`, never by name.
- O3: the card follows the state, whatever the event order. `objective:<id>` progress and one-off signals (alert jump, lock
  break) are latched and may arrive before their step. The tower beats follow where the player is: `possess` is done while
  in a tower, `release_tower` once out of one, and a `needs_tower` step shows `possess` again while the player is in none.
  A step with `total` 1 completes only on DONE, not on a full ratio. `input:pitch` is never latched. A transient step also
  closes once the next objective step after it is reached, so the sequence always reaches its end.
- O4: funnel records are local dictionaries `{event, mission, step?, phase start|end, input_class, t_s, result?, dur_s?}`; `onboarding_step` per step (end result done|passed|skipped|abandoned; `done` only when the step's own objective or signal happened, `passed` when it was closed without that), `onboarding_mission` per mission (end result completed|failed|quit). No network or SDK; nothing is kept without `permitted`, and at most `funnel_max_events` records are kept.
- O5: the skip control takes any touch index (press and release inside), a click, or a held `skip_pad_button` (R3,
  `skip_hold_s`); it sits left of the centre line. R3 does overlap 06 s3.1 look back and s3.3 ping / ping wheel: the same
  hold also opens the ping wheel in Tactical / Commander, so APP-03 suppresses `PING_WHEEL` while `level()` is SKIP
  (06 s3.3 "Tutorial skip").
- O6: a strong nose-down first input returns true from `on_pitch` and shows `ui.onboarding.invert_on` for `note_s`.

## Data owned

`godot/content/ui/onboarding.json` (times, layout, anchors, beats and the acceptance table), `scenes/ui/onboarding_prompt.tscn`.
The acceptance table is shared with GD-30: see `campaign/MODULE.md` "Tutorial acceptance table".

## Test entry points

`godot/test/unit/ui/tutorial/test_onboarding_prompter.gd`, `godot/test/unit/ui/tutorial/test_onboarding_beats.gd`,
`godot/test/unit/ui/tutorial/test_onboarding_view.gd`, `godot/test/unit/ui/tutorial/test_onboarding_orders.gd`, `godot/test/unit/campaign/test_onboarding_bridge.gd`

## Open items (host wiring: task APP-03)

- Create the prompter per tutorial mission with a `FunnelLog` (`permitted` from the age band); call `start`, `advance` each
  frame, `OnboardingBridge.sync` and `OnboardingSignals.feed` each tick, `on_pitch` (switch invert pitch on when true),
  `set_input_class`, `notify(&"client:alert_jump")`, and `finish("quit")` when the player leaves; `drain` the log.
- Set the view's `glyph_set`, `store`, `reduced_motion` and, from the HUD rects, `set_anchor_point`.
- Suppress `PING_WHEEL` while `level()` is SKIP (O5).
- Do not call `advance` while paused, and call `hold_skip(false)` on pause (a release missed while paused would skip on
  resume).
- Parent the view under `HudRoot` so the card stays in the safe area.
- A pointer player with a captured cursor cannot click Skip: free the cursor while `level()` is SKIP.
