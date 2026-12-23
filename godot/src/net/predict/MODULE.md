# net/predict - MODULE.md

Contract for `godot/src/net/predict/**`: client-side prediction of the possessed unit (NET-18; 01 ADR-07, 04 s5.2-s5.4,
R0 C1-07, C2-04, B.5, B.10 A-44, B.24 A-119, B.34 A-164 / A-165, A-178, A-186.4) and the possession hand-off codecs
(04 s2.3 POSSESS_ACK, RELEASED, COMMAND_RESULT). `net/MODULE.md` is at its 300-line cap, so this subsystem has its own
file (as `net/client`, `net/events`). A change to "Public API", "Wire layout" or "Invariants" is a contract change:
contract tests first, same PR (ADR-11); `tools/gen_module_api.py --check` must pass; <= 300 lines (ADR-14).

| Field | Value |
|---|---|
| Responsibility | `Prediction`: the 04 s5.2 state machine, the 64-tick ring of inputs and predicted states, reconcile / replay, hard snap, `render_state(alpha)` with smoothing, epoch handling (INPUT carries the POSSESS_ACK epoch), the DOCKED hold; INPUT for a possessed ground unit or structure (not predicted, NET-68); `PredictStream`: the input stream; `PredictStep`: one predicted tick = the server's step 4 (W12 DOCK claim via `Assist.dock_pick`, the held-press latch, `Assist.auto_dock` substitution) + step 5 (`Kinematics.step_ship` with the R0 A-178 `rate_mult`); `PossessCodec`: the hand-off messages. Not here: sending POSSESS_ACK / RELEASED (server, NET-19), LINK_BRIDGE prediction (the server's bridge ticks are corrected by reconciliation), weapon hits (never predicted, ADR-07). |
| Lane owner tier | Opus |
| May depend on | `core`, `content`; `net` (`Protocol`, `Codec`, `DeadReckon`, `BaselineFrame`, `SnapshotDecoder`, `PilotBlock`, `PilotWire`, `InputSender`, `InputBuffer`, `Roster`, `WireEvent`); `net/client` (`NetSimView`); named `sim` types `Kinematics`, `Assist`, `PilotInput`, `Terrain`, plus `ShipState`, `LandingState`, `ShipSnapshot`, `PadSnapshot`, `BridgeParams` (R0 B.4 A-191: prediction calls `step_ship` and `Assist.auto_dock` exactly as the server; these five are for `net/predict/` only, review-enforced). `AutoDock`, `LandingController`, `LandingParams`, `FlightGains`, `EntityStore`, `BuildFootprint` stay unnamed (mirrored constants / `PadPose` are pinned by tests) |
| Must never touch | Nodes, `await`, signals, `Thread`, `WorkerThreadPool` (web is single-threaded, 03 s11); `EntityStore`, `SimWorld` internals; `server/`, `presentation`, `ui` |
| Autoloads used | None |
| Status | implemented (NET-18). POSSESS_ACK / RELEASED come from the server's `HandoffFlow` (NET-19, `server/handoff/MODULE.md`); the prediction tests run on it. |

## Public API

```gdscript
class_name Prediction extends RefCounted              # net/predict/prediction.gd; one per ClientSession (`ClientSession.prediction`)
enum State { NONE, REQUESTED, PREDICTING, RELEASING, DEAD_HOLD, HANDING_OVER, FORCED_OUT, SUSPENDED }   # 04 s5.2
const HARD_SNAP_M: float; const REQUEST_TIMEOUT_TICKS: int; const DEAD_HOLD_TICKS: int; const SUSPEND_GRACE_TICKS: int   # 8.0 (04 s5.3), 60, 45, 3600
var state: int; var entity: int; var index: int; var epoch: int; var ack_tick: int; var newest: int; var first_input_tick: int
var release_reason: int; var release_pressed: bool; var predicted: bool; var docked: bool
var smooth: PredictSmooth; var sender: InputSender; var ring: PredictRing; var physics: PredictStep; var pilot: PredictPilot; var latch: PredictLatch; var stats: PredictStats
func _init(view: NetSimView, decoder: SnapshotDecoder) -> void
func configure(content: ContentSet, terrain: Terrain) -> void;  func set_doctrine(slot: int, doctrine: int) -> void   # WELCOME player table index; DOCTRINE_HIDDEN = base defs
func flying() -> bool                                 # PREDICTING, RELEASING or HANDING_OVER: sending INPUT (and stepping when `predicted`)
func request(seq: int) -> void;  func on_command_result(seq: int, code: int) -> void   # COMMAND(POSSESS) sent; its COMMAND_RESULT (rejected -> NONE)
func on_release_sent() -> void;  func on_handover_sent() -> void;  func suspend() -> void
func on_possess_ack(a: PossessAck) -> void            # seed the ring at a.tick, sender.reset(epoch), fresh LandingState (A-186.4); older epoch dropped
func on_released(released: int, rel_epoch: int, reason: int) -> void   # current entity + epoch only; DEATH -> DEAD_HOLD, CEILING/MATCH/INVALID/ADMIN -> FORCED_OUT
func on_event(e: WireEvent) -> void                   # DEATH (own), LAUNCHED (own: ends the docked hold), TETHERED(wreck, own) at a DOCK edge (latch)
func update(target: int, input: PilotInput, fresh: bool) -> int   # per 30 Hz tick: reconcile, replay, predict to target (+-1); returns inputs pushed
func reconcile(s: int, f: BaselineFrame, i: int) -> void
func render_state(alpha: float) -> ShipState          # reused scratch; copy what you keep; null unless `predicted`
func state_at(t: int, out: ShipState) -> bool;  func rate_mult_at(t: int) -> float

class_name PredictStream extends RefCounted           # net/predict/predict_stream.gd: one input per tick, pushed to the sender
var release_edge: bool                                # the last push newly pressed RELEASE
func reset() -> void
func push(sender: InputSender, t: int, input: PilotInput, empty_tank: bool) -> PilotInput   # null = A-44 masked reuse; returns the quantised input

class_name PredictStep extends RefCounted             # net/predict/predict_step.gd: step 4 + 5 of the possessed ship
const PHASE_TRANSITION: int; const ABORT_PAD_INVALID: int; const SLOTS: int; const RESCAN_TICKS: int; const EXACT_CACHE: int   # LandingController ordinals (pinned), 8, 30, 32
var view: NetSimView; var terrain: Terrain; var content: ContentSet; var def: ShipDef; var bridge: BridgeParams; var dt: float; var reach_m: float
var own: int; var team: int; var landing: LandingState; var pad_id: int
func _init(net_view: NetSimView) -> void;  func configure(c: ContentSet, t: Terrain) -> void;  func set_doctrine(slot: int, doctrine: int) -> void
func bind(entity: int, def_id: int, owner: int, team_id: int) -> bool   # the owner's doctrine-resolved ShipDef + BridgeParams
func refresh() -> void                                # once per tick after NetSimView.sample: pad caches stale
func claim(st: ShipState, towing: bool) -> int        # A-165 W12 claim at a DOCK edge: free tow slot, nearest free wreck in salvage_hook_m
func substitute(st: ShipState, inp: PilotInput, skip: bool) -> bool   # AutoDock.step mirror: pad pick, ship_snapshot, Assist.auto_dock
func step(st: ShipState, inp: PilotInput, rate_mult: float, fuel_empty: bool) -> void   # Kinematics.step_ship
func pad_radius(d: int) -> float;  func exact_pos(pad: int) -> Vector3   # the server's exact pad position (PadPose, cached per id)
static func copy_input(a: PilotInput, b: PilotInput) -> void;  static func neutral(p: PilotInput) -> void

class_name PredictRing extends RefCounted             # net/predict/predict_ring.gd: 64 ticks, float32 like EntityStore
const SIZE: int; const MASK: int; const EMPTY: int; const LF_OFF: int; const LF_NEAR: int
func clear() -> void;  func has(t: int) -> bool;  func sent(t: int) -> bool
func save_ship(t: int, st: ShipState) -> void;  func load_ship(t: int, st: ShipState) -> bool
func set_input(t: int, inp: PilotInput, by_pilot: bool) -> void;  func input_of(t: int, out: PilotInput) -> void;  func buttons_of(t: int) -> int
func save_landing(t: int, ls: LandingState, pad_id: int) -> void;  func load_landing(t: int, ls: LandingState) -> int
func seed(a: PossessAck, d: ShipDef, ls: LandingState, st: ShipState) -> void

class_name PredictCorrect extends RefCounted          # net/predict/predict_correct.gd: the quantisation-consistency rule, static
const POS_BAND: int; const POS_EDGE: float; const VEL_HALF: float; const ORI_TOL_RAD: float; const FIXED_POS: int; const FIXED_VEL: int; const FIXED_ORI: int   # 3, 3.6, 0.999, 0.006
static func server_pos(f: BaselineFrame, i: int, t: int, grav: bool, g: float, dt: float) -> Vector3
static func server_vel(f: BaselineFrame, i: int, t: int, grav: bool, g: float, dt: float) -> Vector3
static func wire_quat(fwd: Vector3, up: Vector3) -> Quaternion;  static func set_rot(st: ShipState, bits: int) -> void
static func correct(st: ShipState, f: BaselineFrame, i: int, t: int, grav: bool, g: float, dt: float) -> int

class_name PadPose extends RefCounted                 # net/predict/pad_pose.gd: a structure's exact float32 position from its wire position
const MATCH_M: float                                  # 0.25
var terrain: Terrain; var tried: int
func _init(map_terrain: Terrain = null) -> void
func exact(q: Vector3, w: int, h: int) -> Vector3     # Build.stamp's site point of the footprint landing within MATCH_M of q; q when none
func site_point(anchor: int, w: int, h: int, rotation: int) -> Vector3;  func cells(anchor: int, w: int, h: int, rotation: int) -> PackedInt32Array
static func centre_dir(cs: PackedInt32Array) -> Vector3   # BuildFootprint mirror, pinned bit for bit by test_pad_pose.gd

class_name PredictPilot extends RefCounted            # net/predict/predict_pilot.gd: the own pilot block (A-178 TOWING stamps, empty tank, timers)
const FIXED_BOOST: int; const FIXED_FLIP: int
var fuel_empty: bool; var seen: int
func reset(ack_tick: int, empty: bool) -> void;  func intake(tick: int, blk: PilotBlock) -> void;  func towing_at(t: int) -> bool
func fix(st: ShipState, d: ShipDef, blk: PilotBlock) -> int

class_name PredictLatch extends RefCounted            # net/predict/predict_latch.gd: A-164 held-DOCK latch, client copy (A-165)
var tick: int; var end: int; var confirmed: bool
func reset() -> void;  func set_at(t: int, ring: PredictRing, newest: int) -> void;  func note_input(t: int, buttons: int) -> void;  func spent(t: int) -> bool
static func edge(ring: PredictRing, t: int) -> bool

class_name PredictSmooth extends RefCounted           # net/predict/predict_smooth.gd
const SMOOTH_MS: float; const SMOOTH_CLAMP_M: float  # 100 (95 % gone), 3.0
var offset: Vector3; var tick_ms: float
func reset() -> void;  func absorb(shift: Vector3) -> void;  func render(ring: PredictRing, newest: int, alpha: float) -> ShipState

class_name PredictStats extends RefCounted            # net/predict/predict_stats.gd
const ERRORS_MAX: int
var reconciles: int; var corrections: int; var hard_snaps: int; var replayed: int; var assist_ticks: int; var claims: int; var unclaimed: int; var stale_dropped: int
var record_errors: bool; var errors: PackedFloat32Array; var error_ticks: PackedInt32Array
func record(tick: int, err: float) -> void

class_name PossessAck extends RefCounted              # net/predict/possess_ack.gd: POSSESS_ACK as values
var entity: int; var epoch: int; var tick: int; var p: Vector3; var v: Vector3; var rot: Quaternion
var fuel_s: int; var ammo: int; var bombs: int; var rockets: int; var hp: int; var saved_order_kind: int
func copy_from(o: PossessAck) -> void

class_name PossessCodec extends RefCounted            # net/predict/possess_codec.gd: total decoders (CS1), canonical re-encode
const ACK_BYTES: int; const RELEASED_BYTES: int; const RESULT_BYTES: int; const QUAT_NORM_TOL: float; const SLOTS: int   # 60, 13, 5
static func encode_ack(a: PossessAck) -> PackedByteArray;  static func decode_ack(b: PackedByteArray, out: PossessAck) -> bool
static func encode_released(entity: int, epoch: int, tick: int, reason: int, new_possessor: int) -> PackedByteArray
static func decode_released(b: PackedByteArray, out: PackedInt64Array) -> bool   # [entity, epoch, tick, reason, new_possessor]
static func encode_result(seq: int, code: int, detail: int) -> PackedByteArray;  static func decode_result(b: PackedByteArray, out: PackedInt64Array) -> bool   # [seq, code, detail]
static func epoch_older(a: int, b: int) -> bool       # u16 serial order
```

## Wire layout (04 s2.3; little-endian; unchanged by NET-18, PROTOCOL_VERSION not bumped)

- POSSESS_ACK 0x89, channel 3, 60 B: id, entity u32 @1, epoch u16 @5, tick u32 @7, p f32x3 @11, v f32x3 @23, basis quat f32x4 @35 (x, y, z, w; basis x right, y up, z = -forward), fuel_s u16 @51, ammo u16 @53, bombs u8 @55, rockets u8 @56, hp u16 @57, saved_order_kind u8 @59 (255 = none). Rejected: wrong length, entity 0, a non-finite float, |q|^2 off 1 by > 1e-3.
- RELEASED 0x8A, channel 3, 13 B: id, entity u32, epoch u16, tick u32, reason u8 (< ReleaseReason.size()), new_possessor u8 (0-7 or SLOT_NONE).
- COMMAND_RESULT 0x83, channel 0, 5 B: id, seq u16, code u8 (< ResultCode.size()), detail u8 (BuildReject when REJECTED_PLACEMENT, else 0).

## Invariants

- P1 One prediction rule: a predicted tick is exactly the server's step 4 + 5 for that ship: the W12 claim on the DOCK edge (from the client's own input history; `Assist.dock_pick` over the wrecks NetSimView reports TETHERED clear; tow slots from the owner's ShipDef against the wrecks linked to the ship, at least one while the pilot block reports TOWING), `Assist.auto_dock` skipped on the claim tick and while the latch is spent, then `Kinematics.step_ship` with `rate_mult` = `flight_common.tow_turn_rate_mult` when the newest pilot block stamped before the tick (and at or after POSSESS_ACK) has TOWING, else 1.0 (A-178; never wire flags bit 6, never the TETHERED pairs). The tank reads full unless the pilot block reports it empty (thrust zeroed; the burn-out is not predicted). Floats are stored float32 like EntityStore, so a replay is bit-identical to the first pass. The auto-dock pad is the server's exact pose: every structure is placed by `Build.stamp` at its footprint centre, a pure function of (anchor cell, footprint, rotation) and the map terrain, so `PadPose` recovers it from the wire position (no wire change; rotation 0 bit-exact, another rotation that reaches the same cell set as a rotation-0 anchor within 1.5 cm, float32 summation order). Measured: `PredictStep.step` equals the server step to the bit (test_prediction: 3 mm p95 truth error at 150 ms RTT); auto-dock first-prediction p95 0.5 mm (Dart) / 2.4 mm (loaded Hauler), 1 correction each.
- P2 The claim of a tick is taken on its first prediction and kept for its replays. The latch is set by the own claim, confirmed by TETHERED(wreck, own ship) stamped with the edge tick, and cleared by a complete snapshot at or after the edge tick without that pair (same poll as its EVENTS, A-180); a cleared claim re-predicts the edge tick to the snapshot tick at once, so the miss costs at most one reconciliation. No server echo. A claim lost on the edge tick itself (both Haulers claim at step 4, the other wins at step 10) is cleared too: the replay then runs `auto_dock` on the edge tick, which the server skipped (`dock_claimed`), costing one reconciliation (allowed by A-165).
- P3 Reconciliation compares against the client's own mirror entry (BaselineFrame, the dead-reckoned levels both ends hold): a prediction within 3 position levels per ENU axis, inside the held i8 velocity step and within ORI_TOL_RAD of the held quat_s3 is kept bit for bit (no replay); otherwise each failing part moves the least distance into the band, then the ring replays to `newest`. > HARD_SNAP_M, or a snapshot tick outside the ring, reseeds from the server state (a hard snap: shown, not smoothed). Boost / flip timers follow the pilot block when they disagree by more than one wire step.
- P4 Inputs: one per predicted tick, pushed to `sender` (epoch of the newest accepted POSSESS_ACK) and sent by ClientSession on channel 1. Ticks between the ACK tick and the first input tick are neutral and not sent (the server's InputBuffer takes them neutral). A tick without a fresh input reuses the last one with the A-44 mask (BOOST / BRAKE kept, FLIP / DOCK / RELEASE / FIRE cleared). `newest` advances one tick per update within +-1 of the clock's input tick (catch-up below the ring size).
- P5 Epochs: an ACK of an older u16 epoch (serial order) or a repeat while flying is dropped; RELEASED of another entity or epoch is dropped; inputs of a stale epoch die at the server (InputBuffer `rejected_epoch`). An ACK whose entity has no ENTITY_META yet waits up to REQUEST_TIMEOUT_TICKS.
- P6 DOCKED (A-119): the server's parked pose is held for every tick (v, rates zero, nothing stepped or replayed) from the first snapshot with flags bit 2 until a snapshot with bit 2 clear after a LAUNCHED event for the own index; then the prediction reseeds there. No thrust-hold launch is predicted.
- P7 `render_state(alpha)` = lerp / slerp of ticks newest - 1 and newest plus the smoothing offset; a replay's shift of the newest position joins the offset (clamped to SMOOTH_CLAMP_M, 95 % decayed after SMOOTH_MS of render time).
- P8 No allocation per predicted tick; the pad / ship roster scan of the auto-dock pad pick runs when the roster count changes or every RESCAN_TICKS; no Nodes, signals or threads.

- P9 Only a ship is predicted (`predicted`). A POSSESS_ACK for a ground unit or structure flies the same states and the same per-tick INPUT under the acked epoch (the fields mean what 04 s2.4 says for that entity), with no ring, reconcile, empty-tank cut or `render_state`; it is drawn from NetSimView.
- P10 A refused or unanswered COMMAND(POSSESS) sent while flying returns to PREDICTING: the server still holds the old unit (unless its RELEASED or DEATH arrived meanwhile, then NONE).

## Test entry points

- `test/net/test_ground_input.gd`: possessed tower (slews, fires) and ground unit (drives, elevates, stops) at TARGET, never bridged; release and hand-over send nothing stale; ship -> tower -> ship re-seeds; a refused switch.
- `test/unit/net/test_possess_codec.gd`: sizes vs catalogue, round trips, malformed table, epoch wrap, 100,000 mutations per id (0x89, 0x8A, 0x83).
- `test/unit/net/test_predict_parts.gd`: PredictCorrect (kept bit for bit / rounding-edge slack / band clamp / ORI tolerance), PredictPilot A-178 stamps, PredictLatch, PredictSmooth, PredictRing, pinned LandingController ordinals.
- `test/net/test_prediction.gd` (prediction_test): Dart full-stick at 150 ms RTT (clean, and with the 04 s5.3 3 % loss) and TARGET, towing Hauler (A-178) through turns, a drop and a hook: p95 < 1 m, no hard snap.
- `test/net/test_prediction_machine.gd`: the 04 s5.2 transitions, stale ACK / RELEASED, old-epoch inputs rejected, A-44 reuse, teleport = one hard snap.
- `test/unit/net/test_pad_pose.gd`: PadPose vs BuildFootprint bit for bit (all structures.json footprints, 4 rotations, cube edges / corners), exact recovery from wire-error positions, no-match fallback.
- `test/net/test_prediction_dock.gd`: auto-dock parity (first-prediction error and corrections at the same-RTT free-flight level, pad placed by `Build.stamp`), docked hold and launch, loaded Hauler, empty Hauler hook (no assist while held), hook lost (<= 1 reconciliation).
- `test/net/test_prediction_render.gd`: 60 fps displacement CV < 10 %. `test/net/test_prediction_perf.gd`: the prediction share of the 03 s10.2 row (report-only, A-97).

## Open items

- While REQUESTED no INPUT is sent. The 10-tick decay covers a refused switch up to about 300 ms RTT; above that, or when a POSSESS accepted at intake turns invalid before the step (2 s timeout), the held unit flies LINK_BRIDGE until the stream resumes.
- A possessed ground unit or tower is drawn at the NetSimView render tick: its response lags by the round trip plus the interpolation delay (not predicted, 04 s5.2).
- WELCOME carries `DOCTRINE_HIDDEN` for every player today, so a doctrine-modified ship predicts with base defs until the own team's doctrine is sent.
- `busy` (NET-39) = the server's `AutoDock._pick_pad` rule over TEAM_DETAIL pads (occupant or queue head is another ship), plus another ship seen DOCKED inside the pad radius (the occupant before the next 2 Hz row).
- F_BUILDING is not on the wire (04 s5.6 PENDING, R0 A-117): the client pad pick cannot skip a construction site with a pad, which `AutoDock._nearest_pad` does; reconciliation corrects the rare mismatch.
- A TOWING flip in a pilot block does not re-mark already predicted ticks dirty; the band check corrects them.
