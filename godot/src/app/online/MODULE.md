# app/online - MODULE.md

Contract for `godot/src/app/online/**` (APP-02; 03 s10.2, 04 s5): the online source of `MatchController`. A change to
"Public API" or "Invariants" is a contract change: contract tests first, same PR; `tools/gen_module_api.py --check`
must pass; <= 300 lines.

| Field | Value |
|---|---|
| Responsibility | A match played through `ClientSession` / `NetSimView` behind the `MatchController` calls; wire events back to `SimEvent`; end reasons to the screen flow. |
| Lane owner tier | Sonnet (Opus review) |
| May depend on | everything below `app` (`tools/deps.json`) |
| Must never touch | sim internals; `ClientSession` private members; keys or tokens in logs |
| Status | APP-02; retry after a lost connection is NET-20 |

## Public API

```gdscript
class_name OnlineMatchController extends MatchController   # drives ClientSession.tick at rules.tick_hz from _process
signal online_ready                                        # first PLAYING tick; is_running() is true from then on
signal match_ended(outcome: StringName, reason: int)       # once per outcome (LOST may be followed by another)
signal match_resumed                                       # PLAYING again after LOST
func winner_team() -> int                                  # MATCH_END winner, -1 before it
const LOST: StringName; const REFUSED: StringName; const MATCH_END: StringName; const BAD_MAP: StringName; const GAVE_UP: StringName; const FALLBACK_DOCTRINE: StringName
var client: ClientSession; var outcome: StringName; var reason: int
func join(content: ContentSet, transport: Transport, player: int, join_token: PackedByteArray, connectors: Array[Callable] = [], role: int = Protocol.Role.PLAYER) -> Result   # once; the token is sent, not kept; connectors () -> Transport retry a lost link
func leave() -> void                                       # also on _exit_tree; closes the transport
func advance(delta: float) -> void;  func tick_once() -> void
func is_running() -> bool;  func start(_setup: MatchSetup, _content_set: ContentSet, _debug_commands: bool = false) -> Result
func session() -> ServerSession;  func world() -> SimWorld;  func view() -> SimView;  func terrain() -> Terrain;  func events() -> Array[SimEvent]
func tick() -> int;  func removed_is_death(id: int) -> bool;  func render_pose(a: float) -> Transform3D
func possess(id: int) -> CommandResult;  func submit(cmd: Command) -> CommandResult      # ACCEPTED = sent
func sent_seq() -> int                                      # APP-05: wire seq of the last submit(), matched in ClientSession.command_results
func is_paused() -> bool;  func set_paused(_on: bool) -> void
func set_overlay(on: bool) -> void                        # a menu over the match: neutral input, the match runs on
func save_bytes() -> PackedByteArray;  func save_file(_path: String) -> Error
func load_bytes(_bytes: PackedByteArray, _content_set: ContentSet) -> Result;  func load_file(_path: String, content: ContentSet) -> Result
class_name InterestFeed extends Node                       # UX-42 (A-212): the camera's INTEREST_HINT for every online client
var match_host: MatchHost
static func hint(tier: int, focus: Vector3, altitude: float) -> PackedInt32Array

class_name CommandLedger extends RefCounted                 # OnlineMatchController.ledger: one outcome per command sent
enum Outcome { ACCEPTED, REFUSED, NO_ANSWER }
signal answered(seq: int, kind: int, outcome: int, code: int, detail: int)   # silence past the round trip = ACCEPTED
const SETTLE_TICKS: int = 3;  const WAIT_S: float = 3.0
func sent(seq: int, kind: int, server_tick: int) -> void;  func open_count() -> int;  func drop() -> void
func observe(results: Array[Vector3i], server_tick: int, rtt_ticks: int, dt: float) -> void
class_name OnlineSetup extends RefCounted
static func platform() -> int;  static func from_welcome(w: WelcomeInfo, content: ContentSet) -> MatchSetup
class_name NetEventAdapter extends RefCounted
static func to_sim(w: WireEvent, view: NetSimView) -> SimEvent     # inverts EventRouter.SOURCES; unknown reference = 0
class_name OnlineScreens extends RefCounted
static func route(flow: ScreenFlow, outcome: StringName, reason: int, slot: int, team: int, winner: int = -1) -> bool
static func resume(flow: ScreenFlow) -> bool                    # RECONNECTING -> MATCH
```

## Invariants

- N0: the session is ticked at `rules.tick_hz` from `_process` only; `_physics_process` is an empty override.
- N1: one tick is router gestures / RTS tick / `emit_tick` -> `set_pilot_input` (only while possessing) -> `ClientSession.tick`
  -> events -> map load or PLAYING -> possession follow -> `ticked` -> end check. At most `MAX_CATCH_UP` per frame.
- N7 (APP-04): while the link is down or the session is re-joining nothing is possessed (no death cam), no tick is emitted,
  commands are refused and a POSSESS in flight is dropped. A refusal is the COMMAND_RESULT with that POSSESS's sequence
  number. When the reconnect window ends the outcome `GAVE_UP` follows `LOST`.
- N2: `possessed_id` is the predicted ship while the prediction flies, else `player_state(local_slot).possessed`; 0 while the
  prediction holds a death. A POSSESS the prediction abandons raises `possess_rejected` once (the wire result code is not
  public: `REJECTED_ALREADY_POSSESSED` when another slot holds the unit, else `REJECTED_NOT_POSSESSABLE`).
- N3: the flying possessed ship's `AssistContext` pose is `Prediction.state_at(newest)` (06 s2.3) and it renders from `Prediction.render_state(alpha)`; everything else from the two-tick view poses, also a possessed ground unit or tower
  (`Prediction.predicted` false, NET-68).
- N4: `world`, `session`, `ai` are null; save, load, pause and `start` are refused. `App.offline_match` is false.
- N5: the map WELCOME names is loaded into the Terrain the session already holds, checked against the server's map hash
  (all zero = unchecked), then LOADED is sent. A missing or different map ends with `BAD_MAP`.
- N6: end: a refusal gives `Protocol.RefuseReason`, MATCH_END gives `Protocol.MatchEndReason` (also drained as a `MATCH_END`
  `SimEvent`), a transport loss gives `Transport.DisconnectReason`. The router goes to MENU and no command is sent. After
  LOST the session is still ticked until it ends (NET-20's retry runs inside `tick`); PLAYING again resumes the match.
  A death named by an event or held by the prediction is `removed_is_death` before the view drops the entity.
  `OnlineScreens`: MATCH_END -> RESULTS, LOST -> RECONNECTING, anything else restarts at MAIN_MENU.

## Test entry points
- `godot/test/unit/app/test_online_match.gd`, `test_online_ground.gd`, `test_match_flow_online.gd` (rig: `online_rig.gd`; loopback over `LocalTransport`)
