# ui/hud - MODULE.md

Contract for the UX-19 HUD widgets in `godot/src/ui/hud/**` (06 s6.1: threat ring, tower hints, piloted-by badges, pending order,
hand-over toast, canister beacon; A-143 split of `ui/MODULE.md`). The Public API of every script in `ui/hud/` (HudRoot, flight, bomb sight, landing, status: UX-12 to UX-18) moved here verbatim from `ui/MODULE.md`; their invariants U6, U8, U9 stay in the parent.
A change to "Public API" or "Invariants" is a contract change: contract tests first, same PR; `tools/gen_module_api.py --check` must pass; <= 300 lines.

| Field | Value |
|---|---|
| Responsibility | Data and drawing of the six situational HUD widgets, each built from `SimView` reads and `SimEvent`s only. Hosts (app) refresh them at the 06 s6.1 rates (threat 10 Hz, hints and badges 4 Hz, the rest on events) and submit the `Command` from `HandoverToast.accept`. |
| Lane owner tier | Sonnet |
| May depend on | as `ui/MODULE.md`; `ContentDB` for tower envelopes |
| Must never touch | sim internals, `input/`, `camera/`, `net/` sources |
| Autoloads used | `ContentDB` |
| Status | UX-19 implemented |

## Public API

```gdscript
class_name HudRoot extends Control        # scenes/ui/hud_root.tscn; children anchor to the safe rect
signal profile_changed(profile: UiScale.Profile)
var profile: UiScale.Profile
func layout(win_px: Vector2i, factor: float, safe_px: Rect2i) -> void
func refresh(win: Window) -> void
class_name HudMath extends RefCounted     # pure statics (UX-16, 06 s6.2); numbers from content/ui/hud.json
enum Band { DECK, LOW, HIGH, FADE }
static func param(key: String) -> float; static func pitch(f: Vector3, n: Vector3) -> float; static func altitude(pos: Vector3) -> float
static func is_pole(n: Vector3) -> bool
static func heading_deg(f: Vector3, n: Vector3) -> float          # NAN at a pole
static func wrap_deg(a: float) -> float; static func delta_deg(a: float, b: float) -> float
static func limb_dip(h: float) -> float                           # acos(R / (R + h)), R = Sphere.PLANET_RADIUS
static func ladder_marks(pitch_rad: float, step_deg: float, half_range_deg: float) -> PackedFloat32Array; static func ladder_y(mark_deg: float, pitch_rad: float, px_per_deg: float) -> float
static func limb_y(pitch_rad: float, h: float, px_per_deg: float) -> float; static func band(agl: float, alt: float) -> Band; static func uplink(alt: float) -> float
static func uplink_visible(alt: float) -> bool; static func uplink_lost(alt: float) -> bool; static func uplink_pulse(alt: float, t: float) -> float
static func tape_x(bearing: float, heading: float, width_du: float, span_deg: float) -> float
static func barrel_deg(rad: float, min_deg: float, max_deg: float) -> int; static func barrel_fill01(deg: float, min_deg: float, max_deg: float) -> float   # UX-49
class_name BarrelReadoutData extends RefCounted   # UX-49: plain data; shown = def has a barrel and the view receives the field
var shown: bool; var deg: int; var min_deg: int; var max_deg: int; var fill01: float
static func has_barrel(g: GroundUnitDef) -> bool; static func from_def(g: GroundUnitDef, rad: float, received: bool) -> BarrelReadoutData
static func from_view(v: SimView, id: int, g: GroundUnitDef) -> BarrelReadoutData   # not received = field_unknown(id, &"barrel_elevation") where the view has it
class_name BarrelReadoutView extends Control   # scenes/ui/barrel_readout.tscn; "ELEV n" + bar + min / max end marks, nothing when not shown
var data: BarrelReadoutData
var profile: UiScale.Profile
func set_data(d: BarrelReadoutData) -> void
func lines() -> PackedStringArray
class_name ChaseLayout extends RefCounted   # UX-51, UX-56: pure Chase HUD anchors (06 s4.3); hud.json chase_margin_du, chase_gap_du, landing_guide_{w,h,dy}_du, feed_{w,y}_du, chip_{w,h}_du; one bottom-centre anchor in both forms
static func bottom_centre(canvas_du: Vector2, size: Vector2, lift: float = 0.0) -> Vector2
static func guide_rect(canvas_du: Vector2, profile: UiScale.Profile = UiScale.Profile.COMPACT) -> Rect2; static func ladder_rect(canvas_du: Vector2) -> Rect2; static func keepout_rect(canvas_du: Vector2) -> Rect2; static func chip_rect(canvas_du: Vector2) -> Rect2   # UX-68: REGULAR moves the guide left of the ladder + ship keep-out (hud.json landing_guide_keepout_half_w_du, ladder_label_w_du); COMPACT keeps the 06 s4.3 centre anchor; chip_rect = COMPACT shield chip, right of the feed ticker
static func status_pos(canvas_du: Vector2, content: Rect2) -> Vector2; static func barrel_pos(canvas_du: Vector2, content: Rect2, barrel_size: Vector2) -> Vector2   # content = StatusClusterView.content_rect()
class_name ChaseHud extends Control   # UX-51, UX-57: scenes/ui/chase_hud.tscn; StatusCluster + BarrelReadout + ShieldChip + LandingGuide children, all hidden until fed a possessed id
var status: StatusClusterView; var barrel: BarrelReadoutView; var chip: ShieldChipView; var guide: LandingGuideView; var profile: UiScale.Profile
func layout(canvas_du: Vector2) -> void; func set_profile(p: UiScale.Profile) -> void; func hide_all() -> void
func feed(v: SimView, id: int, ground: GroundUnitDef, shield_until_s: float) -> void   # id <= 0 or dead hides both; barrel shown only when BarrelReadoutData.from_view says so; the guide shows only for a possessed ship (not a ground unit or structure), never while the barrel shows (LandingMath.guide_in_chase)
var hook_prompt: WreckHookPromptView; func set_input_context(kind: int, glyph_set: StringName, store: BindingStore) -> void   # UX-52: DOCK label source (InputClass.Kind, DeviceMonitor glyph set, bindings); needs app: the host calls it on class / glyph changes
class_name WreckHookPrompt extends RefCounted   # UX-52 (02 s13, 06 s3.2): pure rule + text of the "{key}: hook wreck" prompt; content/ui/wreck_prompt.json; reads SimView only
const KIND_SHIP: int; const FLAG_TETHERED: int; const FLAG_DOCKED: int   # mirrors of EntityStore.K_SHIP / F_TETHERED / F_DOCKED, test-pinned
static func param(key: String) -> float; static func rect(canvas_du: Vector2) -> Rect2
static func visible(received: bool, tow_slots: int, towed: int, free_dist_m: float, reach_m: float) -> bool   # received and tow_slots > towed and free_dist_m <= reach_m
static func tow_slots_of(v: SimView, ship: int) -> int   # the owner's doctrine-resolved ShipDef.tow_slots (cached per doctrine + content hash); base def when player state is null / unknown / no doctrine
static func from_view(v: SimView, ship: int, tow_slots: int, reach_m: float) -> bool   # nearest free (not TETHERED) wreck, towed = wrecks linked to ship; hidden when wreck_ore < 0 (no data)
static func binding_label(kind: int, glyph_set: StringName, store: BindingStore) -> String; static func text(label: String) -> String   # touch = the Dock button name, gamepad = glyph-set label, pointer = first bound key
class_name WreckHookPromptView extends Control   # scenes/ui/wreck_hook_prompt.tscn; hidden until the ChaseHud shows it
var message: String; func set_message(s: String) -> void
class_name FlightHudData extends RefCounted   # plain data for the instruments
static func from_state(pos: Vector3, vel: Vector3, b: Basis, ground_radius: float, home_dir: Vector3) -> FlightHudData
class_name FlightInstruments extends Control  # scenes/ui/flight_instruments.tscn; ladder, limb tick, tape, blocks, uplink
var data: FlightHudData
var profile: UiScale.Profile
func set_data(d: FlightHudData) -> void
func readout_rects() -> Array[Rect2]
func font_size() -> int
class_name LeadSolver extends RefCounted   # pure statics (UX-17, 06 s6.3): straight-line intercept, no gravity term
static func lead_time(p_s: Vector3, v_s: Vector3, p_t: Vector3, v_t: Vector3, speed: float) -> float   # INF if none
static func lead_point(p_s: Vector3, v_s: Vector3, p_t: Vector3, v_t: Vector3, speed: float) -> Vector3
static func pip_visible(p_s: Vector3, v_s: Vector3, p_t: Vector3, v_t: Vector3, speed: float, range_m: float) -> bool
static func aim_dir(p_s: Vector3, v_s: Vector3, p_t: Vector3, v_t: Vector3, speed: float) -> Vector3
class_name BombSight extends RefCounted    # pure statics (UX-17); physics injected as Callables (step wraps Kinematics.step_projectile)
const NO_IMPACT: Vector4
static func has_impact(r: Vector4) -> bool
static func predict(p: Vector3, v: Vector3, n: Vector3, eject_down_mps: float, step: Callable, ground: Callable, dt: float = 0.0) -> Vector4   # xyz impact, w time to impact
static func hit_predicted(r: Vector4, targets: PackedVector3Array) -> bool
class_name BombSightView extends Control   # scenes/ui/bomb_sight_view.tscn; ring (green on predicted hit), TTI text, lead pips
func set_ring(pos: Vector2, hit: bool, tti: float) -> void
func hide_ring() -> void
func set_pips(p: PackedVector2Array) -> void
class_name LandingMath extends RefCounted   # pure statics (UX-18, 06 s6.4); bands from hud.json gauge_* (mirror flight_common)
enum Zone { SAFE, DAMAGE, DESTROY }
enum Phase { APPROACH, FLARE, HOVER }
static func zone(value: float, safe: float, damage: float) -> Zone   # > limit is the next band, as Collision.landing_band
static func vert_speed(vel: Vector3, pad_up: Vector3) -> float; static func horiz_speed(vel: Vector3, pad_up: Vector3) -> float
static func nose_from_vertical_deg(fwd: Vector3, pad_up: Vector3) -> float; static func zone_vert(v: float) -> Zone; static func zone_horiz(v: float) -> Zone
static func zone_nose(deg: float) -> Zone; static func zone_color(z: Zone) -> Color; static func fill01(value: float, damage_limit: float) -> float
static func safe_tick01(safe: float, damage_limit: float) -> float; static func guide_visible(pad_dist_m: float, agl_m: float, fuel01: float) -> bool; static func guide_in_chase(guide_vis: bool, ship_possessed: bool, barrel_shown: bool) -> bool
static func phase(pad_dist_m: float, agl_m: float) -> Phase; static func pad_offset(pos: Vector3, pad_pos: Vector3, pad_up: Vector3, east: Vector3, north: Vector3) -> Vector2
static func drift_arrow(offset_m: Vector2, pad_radius_m: float) -> Vector2; static func first_free(pads: PackedInt32Array, occupants: PackedInt32Array) -> int
class_name LandingStamp extends RefCounted   # grade stamp data from a LANDING event (extra = grade, q, flags, v_vert, v_horiz); points from scoring.json landing_grade
const SCORING_PATH: String
const FLAG_MANUAL: int; const FLAG_HOT: int; const FLAG_DEAD_STICK: int
const GRADE_KEYS: Array[StringName]
const POINT_KEYS: Array[String]
var ship: int; var pad: int; var grade: int; var q: float; var manual: bool; var hot: bool; var dead_stick: bool
var v_vert: float; var v_horiz: float; var base_points: int; var hot_mult: float; var bonus_points: int
static func from_event(e: SimEvent) -> LandingStamp               # null unless a well-formed LANDING
func total_points() -> int
func label_key() -> StringName
func color() -> Color
class_name StatusMath extends RefCounted   # pure statics (UX-18): Core shield timer, cooldown rings, consumables
enum Boost { READY, ACTIVE, COOLING }
static func shield_remaining_s(until_s: float, clock_s: float) -> float; static func shield_ring01(until_s: float, clock_s: float) -> float
static func shield_visible(team_flags: int, until_s: float, clock_s: float) -> bool; static func ring_fill(cooldown01: float) -> float; static func ring_ready(cooldown01: float) -> bool
static func boost_fill(state: int) -> float;  static func boost_ring_fill(state: int, cooldown01: float) -> float; static func share01(count: int, capacity: int) -> float
class_name LandingHudData extends RefCounted   # plain data, read only through SimView; UX-68: has_fuel, flight (default true; ChaseHud clears them for ground units / structures)
var ship: int; var pad: int; var pad_dist_m: float; var pad_radius_m: float; var agl_m: float
var v_vert: float; var v_horiz: float; var nose_deg: float; var phase: LandingMath.Phase
var visible: bool; var pad_occupied: bool; var drift: Vector2; var docked: bool; var service: Vector3; var waiting: int
var fuel01: float; var ammo: int; var bombs: int; var rockets: int; var flip_cd01: float; var boost: int; var boost_cd01: float
static func from_view(v: SimView, id: int, agl: float, radius_m: float) -> LandingHudData
class_name HudText extends RefCounted   # shared HUD text, bar and ring drawing
static func strip_font_size() -> int   # UX-56: font_du (12 du), the COMPACT status strip text size
static func font_size(profile: UiScale.Profile) -> int
static func text(ci: CanvasItem, pos: Vector2, s: String, col: Color, fs: int, align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT, w: float = -1.0) -> void
static func bar(ci: CanvasItem, r: Rect2, fill01: float, col: Color, tick01: float = -1.0) -> void; static func ring(ci: CanvasItem, c: Vector2, radius: float, fill01: float, col: Color) -> void
class_name LandingGuideView extends Control   # scenes/ui/landing_guide.tscn; three gauges, flare cue, pad ring and drift arrow
const GAUGE_UNIT: Dictionary
var data: LandingHudData
var profile: UiScale.Profile
func set_data(d: LandingHudData) -> void
func content_rect() -> Rect2   # measured extent; COMPACT = 12 du text, wrapped cue and ring right of the widest label, inside landing_guide_{w,h}_du
func worst_labels() -> PackedStringArray; func all_cues() -> PackedStringArray   # current-locale strings the layout is measured with
class_name GuideLayout extends RefCounted   # UX-57: pure COMPACT guide layout, shipped font at the strip size; hud.json guide_* keys
static func fs() -> int; static func text_w(s: String) -> float; static func baseline(i: int) -> float; static func label_rect(i: int, text: String) -> Rect2; static func bar_rect(i: int) -> Rect2
static func col_w(labels: PackedStringArray) -> float; static func right_x(labels: PackedStringArray) -> float; static func right_w(labels: PackedStringArray) -> float
static func cue_rect(cue: String, labels: PackedStringArray) -> Rect2; static func ring_rect(labels: PackedStringArray) -> Rect2
static func all_rects(labels: PackedStringArray, cues: PackedStringArray) -> Array[Rect2]; static func extent(labels: PackedStringArray, cues: PackedStringArray) -> Rect2; static func clear(a: Rect2, b: Rect2) -> bool
class_name ServicePanelView extends Control   # scenes/ui/service_panel.tscn; DOCKED: fuel / ammo / repair bars, waiting note, "thrust to launch"
const BARS: Array[StringName]
var data: LandingHudData
var profile: UiScale.Profile
func set_data(d: LandingHudData) -> void
func fills() -> PackedFloat32Array
class_name GradeStampView extends Control   # scenes/ui/grade_stamp.tscn; shown stamp_hold_s after a LANDING event
signal finished
var stamp: LandingStamp
var profile: UiScale.Profile
var left_s: float
func show_event(e: SimEvent) -> bool
func lines() -> PackedStringArray
class_name ShieldChipView extends Control   # UX-56: scenes/ui/shield_chip.tscn; COMPACT Core shield chip (ring + SHIELD m:ss)
func set_shield(left: float, ring: float) -> void
class_name StatusClusterView extends Control   # scenes/ui/status_cluster.tscn; consumables, flip / boost rings, Core shield badge
var data: LandingHudData
var profile: UiScale.Profile
var shield_left_s: float
var shield_ring01: float
var shield_shown: bool
func set_data(d: LandingHudData) -> void
func set_shield(team_flags: int, until_s: float, clock_s: float) -> void
func strip() -> bool   # UX-56: COMPACT low strip (<= 216 x 40 du, HudText.strip_font_size() 12 du, no shield badge)
func content_rect() -> Rect2   # UX-51: drawn extent in du from the control origin (rings and rows start at x 0)
func rows() -> Array[PackedStringArray]; func row_ids() -> Array[StringName]; func rings_shown() -> bool   # UX-68: FUEL only when data.has_fuel, bombs / rockets / flip / boost rings only when data.flight (a ship); a Siege Crawler shows AMMO only
class_name ThreatMath extends RefCounted   # pure statics (UX-19, 06 s6.1)
static func angle(rel: Vector3, b: Basis) -> float; static func ring_pos(a: float, radius: float) -> Vector2   # angle 0 = up, clockwise positive, (-PI, PI]
static func intensity(dist: float, range_m: float) -> float; static func ahead(rel: Vector3, b: Basis) -> bool
class_name ThreatArrow extends RefCounted   # plain data
var id: int; var angle: float; var dist: float; var intensity: float; var ahead: bool
class_name ThreatData extends RefCounted    # hostiles within threat_range_m, visible to the team, nearest first, at most threat_max_arrows
var arrows: Array[ThreatArrow]; var rocket_lock: bool; var rockets: int
static func from_view(v: SimView, ship: int, team: int) -> ThreatData
class_name TowerHint extends RefCounted     # one hint per hostile tower type in its sensor range, nearest first, at most tower_hint_max
enum Rule { BELOW, ABOVE }
var tower: int; var def: StringName; var rule: Rule; var limit_m: float; var inside: bool; var dist: float
static func rule_for(env: Dictionary) -> Rule; static func limit_for(env: Dictionary) -> float; static func in_envelope(env: Dictionary, h_rel: float, agl: float) -> bool
static func key(r: Rule) -> StringName; static func from_view(v: SimView, ship: int, team: int, agl: float) -> Array[TowerHint]
func text() -> String
class_name PilotBadge extends RefCounted    # plain data
var entity: int; var slot: int; var label: String; var pos: Vector3
class_name PilotedBadges extends RefCounted
static func from_view(v: SimView, local_slot: int, local_team: int, names: Dictionary) -> Array[PilotBadge]   # names: slot -> display name (lobby roster)
static func name_of(slot: int, names: Dictionary) -> String   # roster name or the localised "Player N"
class_name PendingLine extends RefCounted   # "Order from Aino: escort Bomber 2 (on release)"
var entity: int; var kind: int; var issuer: int; var issuer_name: String; var target: int; var target_label: String
static func from_view(v: SimView, id: int, names: Dictionary, label: Callable) -> PendingLine   # null when no pending order; Callable(id: int) -> String
static func verb_key(k: int) -> StringName
func text() -> String
class_name HandoverToast extends RefCounted # one toast, replaced by a newer request
var entity: int; var requester: int; var requester_name: String; var left_s: float
func on_event(e: SimEvent, v: SimView, local_slot: int, names: Dictionary) -> bool   # POSSESS_REQUESTED for the local pilot opens it; RELEASED / HANDOVER of the entity closes it
func tick(dt: float) -> void; func active() -> bool; func dismiss() -> void
func accept(local_slot: int) -> Command   # HANDOVER of the entity to the requester, null when closed
func text() -> String
class_name BeaconPip extends RefCounted     # plain data
var canister: int; var pos: Vector3; var dist: float; var x: float; var on_tape: bool
class_name BeaconTracker extends RefCounted # team canisters from CANISTER_DEPLOYED / CANISTER_COLLECTED
func on_event(e: SimEvent, local_team: int) -> void; func count() -> int; func clear() -> void
func pips(ship_pos: Vector3, heading_deg: float, width_du: float, span_deg: float) -> Array[BeaconPip]   # x via HudMath.tape_x, pinned to the tape edge when off it
func positions() -> PackedVector3Array       # world markers for presentation
class_name ThreatOverlayView extends Control   # scenes/ui/threat_overlay.tscn; ring, hint lines, pending line, toast, beacon pips
var profile: UiScale.Profile
func set_threats(d: ThreatData) -> void; func set_hints(h: Array[TowerHint]) -> void; func set_pending(p: PendingLine) -> void
func set_toast(t: HandoverToast) -> void; func set_beacons(p: Array[BeaconPip]) -> void; func set_badges(b: Array[PilotBadge], screen: PackedVector2Array) -> void
func lines() -> PackedStringArray; func font_size() -> int
class_name PipMath extends RefCounted     # UX-15; pure statics for the 2D PiP
const PATCH_N: int; const SHADE_LO: float; const SHADE_HI: float; const REACH: float; const KIND_SHIP: int; const DOT_MASK: int; const HILL_GAIN: float; const HILL_LIMIT: float
static func offset(focus: Vector3, p: Vector3, radius_m: float, half_px: float) -> Vector2      # north-up, +y south
static func in_panel(off: Vector2, half: Vector2) -> bool
static func patch_dir(focus: Vector3, x: int, y: int, n: int, radius_m: float, aspect: float = 1.0) -> Vector3; static func patch_width(n: int, aspect: float) -> int
static func patch_image(terrain: Terrain, focus: Vector3, radius_m: float, n: int = PATCH_N, aspect: float = 1.0) -> Image   # cached terrain patch
static func label_key(target: int) -> StringName                                                 # hud.pip.home / alert / pinned
class_name PipSchematic extends Control   # UX-15; terrain patch + one dot per visible ship / structure, redrawn at schematic_hz
const DOT_DU: float; const STRUCT_DU: float
var radius_m: float; var focus: Vector3; var terrain: Terrain; var dots: int
func set_focus(dir: Vector3) -> void; func refresh(v: SimView, team: int) -> void; func patch_size() -> Vector2i
class_name PipView extends Control        # UX-15; 06 s5.6: the PiP panel, a SubViewport on the shared World3D or the PipSchematic
signal tapped();  signal mode_changed(mode: int)
const VFX_LAYER_BIT: int; const LAYERS_ALL: int; const NEAR_FLOOR_M: float
var cam: PipCamera; var policy: PipPolicy; var terrain: Terrain; var team: int; var target_fps: int; var view_source: Callable; var fov_deg: float
var renders: int; var last_draw_calls: int; var peak_draw_calls: int; var compact: bool; var viewport: SubViewport; var camera3d: Camera3D; var schematic: PipSchematic
func bind(p_cam: PipCamera, p_policy: PipPolicy, p_terrain: Terrain, p_team: int) -> void;  func set_profile(p: UiScale.Profile) -> void;  func apply_policy() -> void
```

## Invariants

- U13: the threat ring shows only hostile (team differs), `visible_to` entities within `hud.json` `threat_range_m` (2,000 m), nearest first, at most `threat_max_arrows`; `rocket_lock` iff `incoming_rockets(ship) > 0`. Arrow angle is measured in the ship basis (0 = up, clockwise positive), intensity falls linearly to 0 at the range.
- U14: a tower hint derives from the tower def envelope in `ContentDB` (`h_rel_min`, `h_rel_max`, `target_agl_min`), never from literals: `target_agl_min > 0` -> "stay below" that AGL, else `h_rel_min > 0` -> "stay below" it, else "climb above" `h_rel_max`. `inside` is true when the ship's height above the tower is within the envelope and its AGL is at least the floor.
- U15: badges are shown for own-team ships with `control_state == POSSESSED` flown by another player; names come from the roster the host passes, never from literals. The pending line reads `pending_order`; the toast opens only for a `POSSESS_REQUESTED` whose entity the local player pilots, lasts `toast_s` (8 s, 01 s4.4) and `accept` yields the `HANDOVER` Command (`target` entity, payload u8 requester slot, as `ControlMachine`).
- U16: beacons come from CANISTER_DEPLOYED events of the local team only and end on CANISTER_COLLECTED; the compass pip uses `HudMath.heading_deg` and `HudMath.tape_x`. All text is a locale key (`hud.threat.*`, `hud.tower.*`, `hud.pending.*`, `hud.toast.*`, `hud.badge.*`, `hud.beacon.*`); text never below `font_du_min` (9).
- U18: the PiP (UX-15) is a `SubViewport` of `PipPolicy.px` on the match's own `World3D` (no second world), without MSAA or positional shadows, at `lod_bias` x the main mesh LOD threshold, with a camera mask that drops layer 20 (`VFX_LAYER_BIT`: particles, trails, decals); it refreshes only when `PipPolicy.render_due`. In SCHEMATIC no 3D render is requested (`renders` stays 0). The PiP viewport's `VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME` is fed to the policy after each refresh; over `budget()` (150 PC, 60 mobile) for 30 frames in a row, the panel switches to the schematic by itself (test-enforced). The border flashes via `PipCamera.flash_lit`; a tap emits `tapped`; labels are `hud.pip.*` keys.

## Data owned

`content/ui/hud.json` keys `threat_*`, `tower_mask`, `tower_hint_max`, `toast_s`, `beacon_pip_du`; `scenes/ui/threat_overlay.tscn`.

## Test entry points

`godot/test/unit/ui/hud/test_chase_hud.gd` (UX-51: Crawler vs Dart in a LocalSimView world), `godot/test/unit/ui/test_threat_hud.gd` (U13, U14), `test_hud_social.gd` (U15, U16), `test_threat_overlay_scene.gd`; scripted views in `hud_scenario_view.gd`.

`godot/test/unit/ui/hud/test_pip_view.gd` (U18: schematic maths and dots, viewport set-up, 2D fallback by draw calls and by a slow main view, tap, profile size; double `pip_mock_view.gd`).

## Open items
- The status cluster is shown for any possessed entity (its fields read 0 for units without them).
- `StatusMath.boost_fill(state)` deprecated by GD-46 (no caller); delete at a major version, by ADR (10 s4.1).

needs app: refresh `ThreatData`, `TowerHint.from_view` (agl from terrain), `PilotedBadges` and the pip list at their rates, feed `SimEvent`s to `HandoverToast` / `BeaconTracker`, project badge positions through the camera, submit `HandoverToast.accept`; the roster names come from the lobby.
needs sim: `Command.handover(player, entity, to_slot)` builder (UX-19 builds the Command by hand); the `ids_near` mask for hostiles is a kind bitmask, there is no HOSTILE team mask.
needs presentation: the world marker for a beacon (`BeaconTracker.positions`).

needs presentation (UX-15): put particle, trail and decal instances on `VisualInstance3D` layer 20 (`PipView.VFX_LAYER_BIT`) so the PiP camera culls them; until then only the viewport-level savings apply.
needs app (UX-15): `MatchUiHost` now reads `App.settings` itself; `MatchUiHost.quality` is set by `DevMatch` only (the real match scene, UX-60 / UX-54, does the same).
