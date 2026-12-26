# server - MODULE.md

Contract for `godot/src/server/**`, v0.2 (NET-14 `ClientLink`, NET-15 `ServerSession`, NET-16 `ProtocolValidator`). Source of truth: 04 s2.2, s7, s8, s11
and R0 C2-04 / C2-12 / C2-27, B.19 A-101, B.32 A-156. NET-38 writes the final contract and appends to this file. A change to "Public API" or
"Invariants" is a contract change: contract tests first, same PR (ADR-11); `tools/gen_module_api.py --check` must pass; <= 300 lines.

| Field | Value |
|---|---|
| Responsibility | The authoritative match process: per-client links (handshake, state machine, queues, rate limits, strikes), the `ServerSession.tick()` loop of 04 s7 with its `TickBudget`, the `SimView` -> `SnapshotFrame` adapter, the headless entry `main.gd` and its flags; `ProtocolValidator` (NET-16); later `MatchConfig`, FleetAgent. It owns no sim rules: game legality stays in `SimWorld.apply_command`. |
| Lane owner tier | Sonnet for links and validators; Opus for `ServerSession.tick()` and handoff flows (NET-15, NET-19) |
| May depend on | `core`, `content`, `sim`, `sim_ai`, `net`, `platform` (`tools/deps.json`) |
| Must never touch | `presentation`, `ui`, `input`, `camera`, `app`; Nodes anywhere but `main.gd`; `await`; `Thread` (web is single-threaded, 03 s11; only `app/offline_host.gd` may tick a session on a Thread) |
| Autoloads used | None in link code; `Log` in `ServerSession.add_bot`, `MatchLifecycle`, `MatchConfig.new_world`, `ServerFeed` (a refused KEYFRAME), `ServerIngress` (a refused join token) and `main.gd`, never per packet or entity |
| Status | `ClientLink`, `TokenBucket`, `LinkLimits`, `HelloMsg` (NET-14); `ServerSession`, `ServerIngress`, `ServerFeed`, `ServerPeer`, `FrameFiller`, `ShotHarvest`, `TickBudget`, `ServerFlags`, `ServerMain` (NET-15); `ProtocolValidator`, `GhostMemory` (NET-16); the match lifecycle (NET-22, `match/MODULE.md`); `JoinToken` and friends (NET-27, `token/MODULE.md`); `HandoffFlow` (NET-19, `handoff/MODULE.md`); everything else planned |

## Public API

The match lifecycle (NET-22: `MatchConfig`, `MatchLifecycle`, `MatchEndMsg`, `StartKits`) is documented in `match/MODULE.md`.

```gdscript
class_name TokenBucket extends RefCounted             # server/token_bucket.gd: 04 s11.4 bucket on integer ms
var rate_per_s: float; var burst: float
func _init(p_rate_per_s: float, p_burst: float, now_ms: int) -> void   # starts full
func take(now_ms: int, cost: float = 1.0) -> bool
func available(now_ms: int) -> float

class_name LinkLimits extends RefCounted              # server/link_limits.gd: 04 s2.2 / s11.3 / s11.4 numbers
const CHANNEL_CAP: PackedInt32Array                   # [1024, 64, 2048, 2048] inbound hard caps per channel
var hello_timeout_ms: int; var load_timeout_ms: int; var close_delay_ms: int      # 5000, 60000 (match_rules.json), 500
var packets_per_s: float; var packet_burst: float; var bytes_per_s: float; var byte_burst: float   # 120, 120, 8192, 8192
var command_per_s: float; var command_burst: float    # 10, 30 (rules.json)
var chat_per_s: float; var chat_burst: float; var ping_per_s: float; var ping_burst: float   # 2, 5, 1, 3
var keyframe_interval_ms: int; var strike_limit: int; var strike_window_ms: int; var kick_ban_ms: int   # 5000, 20, 60000, 60000
var input_queue_max: int; var control_queue_max: int  # 16, 32
var pick_per_s: float; var pick_burst: float          # DOCTRINE_PICK: 2, 4 (NET-46)
static func channel_cap(channel: int) -> int
static func from_defs(rules: RulesDef, match_rules: MatchRulesDef) -> LinkLimits

class_name HelloMsg extends RefCounted                # server/hello_msg.gd: one parsed HELLO (0x01)
var version: int; var content_hash: PackedByteArray; var token: PackedByteArray; var build: int
var platform: int; var input_class: int; var role: int; var session_id: int; var secret: PackedByteArray
static func decode(b: PackedByteArray) -> HelloMsg    # null on any malformation

class_name ClientLink extends RefCounted              # server/client_link.gd: one connected client (04 s7, s11)
enum State { PRE_HELLO, LOADING, LOADED, PLAYING, CLOSING, CLOSED }
enum Verdict { QUEUED, DROPPED_CHANNEL, DROPPED_SIZE, DROPPED_RATE, DROPPED_STATE, MALFORMED, VIOLATION }
enum CloseReason { NONE, HELLO_TIMEOUT, LOAD_TIMEOUT, REFUSED, KICKED, TRANSPORT }
const KICK_TEXT: String
var conn: int; var transport: Transport; var limits: LinkLimits; var state: State; var close_reason: CloseReason
var slot: int; var team: int; var session_id: int; var direct_view: bool; var strikes: int
var hello: HelloMsg; var expected_map_hash: PackedByteArray; var loaded_map_hash: PackedByteArray
var connected_ms: int; var welcomed_ms: int; var close_at_ms: int; var last_seq: int; var taken_seqs: PackedInt32Array
var dropped_rate: int; var dropped_size: int; var dropped_channel: int; var dropped_state: int; var dropped_queue: int; var malformed: int; var packets_in: int; var bytes_in: int; var bytes_out_direct: int
func _init(p_conn: int, p_transport: Transport, p_limits: LinkLimits, now_ms: int) -> void
func on_packet(channel: int, bytes: PackedByteArray, now_ms: int) -> Verdict   # transport entry; never throws
func take_commands() -> Array[Command];  func take_control() -> Array[PackedByteArray];  func take_inputs() -> Array[PackedByteArray]
func accept(w: WelcomeInfo, now_ms: int) -> bool      # sends WELCOME, PRE_HELLO -> LOADING
func refuse(reason: int, server_version: int, text: String, now_ms: int) -> void   # REFUSE, close after close_delay_ms
func start_playing() -> void                          # LOADED -> PLAYING
func send_command_result(seq: int, code: int, detail: int) -> void
func add_strike(n: int, now_ms: int) -> void;  func strikes_recent(now_ms: int) -> int
func update(now_ms: int) -> void                      # HELLO / LOADED timeouts and the delayed close
func on_transport_closed() -> void;  func is_closed() -> bool
class_name TickBudget extends RefCounted              # server/tick_budget.gd: per-phase wall time of ServerSession.tick() (04 s7, s14)
enum Phase { POLL, COMMANDS, INPUTS, SIM, INTEREST, SNAPSHOTS, EVENTS, REPLAY, HOUSEKEEPING }
const PHASE_COUNT: int; const NAMES: PackedStringArray; const TOTAL: int; const WINDOW: int; const NONE: int; const HIST_BUCKETS: int   # 9; phase names; 9 (whole tick); 900; -1; 320
var ticks: int; var current: int; var last_us: PackedInt64Array   # current = the phase running now, NONE outside a tick
func begin() -> void;  func mark(phase: int) -> void;  func end() -> void   # mark closes `phase` and makes phase + 1 current
func percentile_us(phase: int, q: float) -> int       # nearest rank over the last WINDOW ticks; TOTAL = the tick
func quantiles_us(phase: int, qs: PackedFloat64Array) -> PackedInt64Array;  func match_percentile_us(phase: int, q: float) -> int   # NET-35: one sort; whole match (histogram)
func export() -> Dictionary                           # {"ticks", "<phase>" / "total": {last_us, p50_us, p95_us, max_us}, "row12_p95_us"}
func line() -> String                                 # "TICK_BUDGET ticks=N poll=p50/p95 ... total=... row12_p95=..."

class_name ServerFlags extends RefCounted             # server/server_flags.gd: --role server --pool-slot N [--enet-port P] [--ws-port P]
const ROLE_SERVER: StringName; const POOL_SLOTS: int; const ENET_PORT_BASE: int; const WS_PORT_BASE: int; const PORT_MAX: int   # &"server"; 7; 30000; 31000; 65535
var role: StringName; var pool_slot: int; var enet_port: int; var ws_port: int; var error: String   # ports default to base + pool_slot (04 s12.2); 0 = off
func ok() -> bool
static func parse(args: PackedStringArray) -> ServerFlags   # never throws; `error` names the first problem
static func from_role(all_args: PackedStringArray) -> PackedStringArray   # the engine's argument list from the first --role on

class_name ServerMain extends Node                    # server/main.gd + main.tscn: the headless match process (04 s7)
const EXIT_BAD_FLAGS: int;  const EXIT_NO_KEYS: int   # 2; 3
static func refusal(s: ServerSession) -> String       # why `start` refuses `s` (no verifier / unusable keys); "" = none
var flags: ServerFlags; var session: ServerSession; var lifecycle: MatchLifecycle; var telemetry: ServerTelemetry   # metrics/MODULE.md (NET-35)
func start(s: ServerSession, listeners: Array[Transport]) -> void   # then one session.tick() per _physics_process
func start_match(m: MatchLifecycle, listeners: Array[Transport]) -> void   # `start`, then one m.tick() per _physics_process

class_name ServerSession extends RefCounted           # server/server_session.gd: the 04 s7 loop
const SLOTS: int; const TRANSPORT_SHIFT: int; const NO_SEAT: int   # 8; 16; -1
var budget: TickBudget; var feed: ServerFeed; var phase: int; var limits: LinkLimits; var replay: ReplayWriter   # phase = Protocol.SessionPhase (MatchLifecycle drives it)
var reconnect: ReconnectFlow                           # NET-20: secrets, grace, PLAYER_STATUS (reconnect/MODULE.md)
var tokens: JoinTokenVerifier                         # null = no token (offline / listen); set = HELLO needs a JoinToken (token/MODULE.md)
var content_hash: PackedByteArray; var map_id: String; var map_hash: PackedByteArray; var last_events: Array[SimEvent]   # content_hash empty = any HELLO hash
var refused: int; var commands_applied: int; var commands_rejected: int; var stats: SessionStats;  func tick_hz() -> int   # NET-35: metrics/MODULE.md
var spectators: Spectators;  var team_out: TeamOut     # NET-26 spectators, NET-70 defeated teams' players (spectator/MODULE.md)
var seat_slot: PackedInt32Array; var seat_team: PackedInt32Array; var seat_key: PackedInt32Array; var bot_slot: PackedInt32Array; var bot_tier: PackedInt32Array
var handoff: HandoffFlow; var possessed: PackedInt32Array; var epoch: PackedInt32Array   # handoff/MODULE.md; per slot: possessed EntityId (0 none), possession epoch u16
var slot_name: PackedStringArray                     # per slot: WELCOME players[].name of a human
var lobby: LobbyPhase;  func doctrine_index(slot: int) -> int   # NET-46: match/MODULE.md; WELCOME doctrine, hidden before LOADING
func _init(sim_world: SimWorld, content: ContentSet, driver: AiDriver = null, defs: NetDefs = null) -> void   # set_ai_hook(driver) once
func world() -> SimWorld;  func ai() -> AiDriver;  func peers() -> Array[ServerPeer];  func peer_of_slot(slot: int) -> ServerPeer
func epoch_of(slot: int) -> int;  func possessed_of(slot: int) -> int;  func now_ms() -> int;  func match_slots() -> PackedInt32Array
func add_transport(t: Transport) -> void;  func add_human_seat(slot: int, team: int) -> void   # with `_init`: supersede 01 s9.4 (R0 A-180)
func add_bot(slot: int, difficulty: StringName) -> void   # forwards to AiDriver.add_bot (R0 A-181); bad slot / difficulty: Log.error, no change
func drop_human_seat(slot: int) -> void               # removes an unclaimed human seat (slot filling)
func claim_seat(p: ServerPeer) -> int                 # a free seat no `reconnect.held`, never-used ones first, or NO_SEAT
func claim_slot(p: ServerPeer, slot: int) -> int      # the seat of the token's slot, or NO_SEAT
func tick() -> void
func validator() -> ProtocolValidator                 # built on first use (NET-16)

class_name ServerIngress extends RefCounted           # server/server_ingress.gd: steps 2-3, static
const HINT_BYTES: int; const REQUEST_BYTES: int; const LEAVE_BYTES: int   # 8; 2; 2
static func pump_link(s: ServerSession, p: ServerPeer, now_ms: int, tick: int) -> void   # HELLO, LOADED, control, COMMANDs
static func pump_inputs(s: ServerSession, p: ServerPeer, sim_tick: int, now_ms: int) -> void   # INPUT, SNAPSHOT_ACK, PING; a fresh PILOT_INPUT for sim_tick

class_name ServerPeer extends RefCounted              # server/server_peer.gd: one connection's net state
var key: int; var link: ClientLink; var store: BaselineStore; var interest: InterestClient; var roster: Roster; var audience: EventAudience; var team_out_due: bool; var team_out_keyframes: int   # NET-35
var keyframes: KeyframePolicy; var refresh: RollingRefresh; var inputs: InputBuffer; var pilot: PilotBlock
var governor: RateGovernor; var detail: TeamDetailSender; var replaced: bool; var reconnecting: bool; var quit: bool; var status_told: bool   # NET-20
var acked_epoch: int; var joined: bool; var kf_scope: int; var kf_indices: PackedInt32Array; var c_live: PackedInt32Array; var refresh_out: PackedInt32Array
var bytes_out: PackedInt64Array; var packets_out: PackedInt64Array; var max_unreliable: int; var snapshot_ticks: int; var keyframes_sent: int; var playing_since: int
func _init(p_key: int, p_link: ClientLink) -> void;  func begin_play(slot: int, team: int, tick: int) -> void
func send(channel: int, bytes: PackedByteArray) -> void;  func send_all(channel: int, list: Array[PackedByteArray]) -> void;  func is_playing() -> bool
func wire() -> Transport;  func watches() -> bool      # NET-26: under the delay buffer; spectator or `team_out` (NET-70)

class_name ServerFeed extends RefCounted              # server/server_feed.gd: steps 5-6 (world -> wire)
const TEAM_STATE_PERIOD: int; const DETAIL_PLAYER_BYTES: int; const DETAIL_HEAD_BYTES: int; const EARLY_NONE: int   # 15; 11; 12; 0xFFFF
const PART_FILL: int; const PART_PREPARE: int; const PART_BEGIN: int; const PART_SHOTS: int; const PART_ASSIGN: int; const PART_COUNT: int
var codec: SnapshotCodec; var part_us: PackedInt64Array; var interest: Interest; var router: EventRouter; var filler: FrameFiller
var detail: TeamDetailFeed                            # NET-20: TEAM_DETAIL per peer (reconnect/MODULE.md)
var shots: ShotHarvest; var keyframe_codec: KeyframeCodec; var tick_hz: int   # part_us: the last tick's sub-timings (perf notes)
func _init(content: ContentSet, defs: NetDefs = null) -> void
func prepare(world: SimWorld, t: int, events: Array[SimEvent]) -> void   # fill, prepare_tick once, Interest.begin_tick once, shots
func assign(p: ServerPeer, t: int, own_id: int) -> void   # interest, roster joins + ENTITY_META, keyframe trigger
func send_world(p: ServerPeer, world: SimWorld, t: int, own_id: int, slots: PackedInt32Array) -> void   # KEYFRAME block or SNAPSHOT, TEAM_STATE
func route(peers: Array[ServerPeer], t: int, events: Array[SimEvent]) -> void   # EVENTS, PROJECTILE_BATCH, then ROSTER_REMOVE
func team_state_bytes(view: SimView, team: int, t: int) -> PackedByteArray
static func team_detail_full(view: SimView, t: int, slots: PackedInt32Array) -> PackedByteArray   # deprecated (NET-20, unused): TeamDetailFeed sends TEAM_DETAIL; delete at a major version

class_name FrameFiller extends RefCounted             # server/frame_filler.gd: the SimView -> SnapshotFrame adapter + authoritative Roster
const BOOST_STEPS: int                                # 63
var frame: SnapshotFrame; var roster: Roster; var defs: NetDefs; var rows_entities: int
func _init(content: ContentSet, net_defs: NetDefs = null) -> void
func fill(world: SimWorld, tick: int) -> void;  func mark_under_fire(events: Array[SimEvent]) -> void
func row_of_slot(s: int) -> int;  func id_at(i: int) -> int   # entity slot -> row (-1); roster index -> live EntityId (0)
func pilot_block(world: SimWorld, id: int, out: PilotBlock) -> bool   # own possessed ship's 15 B block; boost rule S6

class_name ShotHarvest extends RefCounted             # server/shot_harvest.gd: the tick's new slug / flak / rail shots
const KIND_BITS: int; const STRAIGHT_KINDS: int
var buffer: ShotBuffer
func harvest(world: SimWorld, tick: int) -> void

class_name ProtocolValidator extends RefCounted       # server/protocol_validator.gd: the 04 s11.3 table, before apply_command (NET-16)
const TICK_PAST: int; const TICK_FUTURE: int; const PAYLOAD_MAX: int; const BUILD_BYTES: int; const SLOTS: int   # 90; 30; 256; 7; 8
const NO_ENTITY: int; const POLICY_OFF: StringName; const POLICY_ECONOMY: StringName
var adjutant_policy: StringName; var ranked: bool; var debug_commands: bool   # V-ADJ / V-DBG inputs; NET-22 sets them from MatchConfig
var auto_economy_slots: int;  func set_auto_economy(slot: int, on: bool) -> void   # AI-29: the "Auto economy" lobby tag, required under `economy`; profile 1 is never accepted
const PROFILE_CARETAKER: int; const PROFILE_ECONOMY: int                       # 1; 2
var ghosts: GhostMemory; var order_rules: OrderRules                          # V-ORD: ghost contacts; order_rules.json classes
var strikes: int; var detail: int; var checked: int; var rejected: int; var struck: int   # strikes / detail: of the latest check
func _init(world: SimWorld, content: ContentSet) -> void
func check(cmd: Command, slot: int, team: int, server_tick: int, phase: int, local: bool = false) -> int   # CommandResult.Code; ACCEPTED -> sim
func input_strikes(conn_key: int, buffer: InputBuffer) -> int   # V-INP: new strikes (1 per 100 bad INPUT packets), per ServerPeer.key
func on_accepted(cmd: Command, server_tick: int) -> void   # after the sim accepted it: files REQUEST_POSSESS, clears HANDOVER / POSSESS / RELEASE
func forget_connection(conn_key: int) -> void
func observe(server_tick: int, teams: PackedInt32Array) -> void   # ghost sampling, every GhostMemory.PERIOD_TICKS

class_name GhostMemory extends RefCounted             # server/ghost_memory.gd: last-known enemy contacts per team (V-ORD ghost rule)
const PERIOD_TICKS: int; const TEAMS: int             # 15; 8
var timeout_ticks: int; var period: int              # order_rules.json ghost_timeout_s * tick_hz
func _init(ghost_timeout_s: float, tick_hz: int) -> void
func observe(view: SimView, teams: PackedInt32Array, tick: int) -> void;  func note(team: int, id: int, tick: int) -> void
func is_fresh(team: int, id: int, tick: int) -> bool
```

## Invariants

1. I1: `on_packet` never throws and never touches the sim; every packet that fails a gate is dropped and counted, never
   half-parsed (04 s7, s11.4). Gate order: channel and channel hard cap, packet bucket, byte bucket, message id, catalogue
   size, state, handler.
2. I2: a reserved or server-bound id, a short or malformed HELLO / LOADED / COMMAND is a strike; rate drops, wrong channel,
   oversize, wrong state and duplicate or stale `seq` are not (04 s11.3 V-ANY, s11.4).
3. I3: HELLO must arrive within `hello_timeout_ms` (5 s) of connect, LOADED within `load_timeout_ms` (60 s,
   `match_rules.json`) of WELCOME; the link closes through `Transport.close` and reports `HELLO_TIMEOUT` / `LOAD_TIMEOUT` (04 s2.2).
4. I4: `refuse` sends REFUSE then closes `close_delay_ms` (500 ms) later; a CLOSING or CLOSED link ignores all packets.
5. I5: COMMAND uses the `rules.json` bucket (10/s, burst 30): excess answers `COMMAND_RESULT REJECTED_RATE` with the seq and
   is not struck. CHAT 2/s burst 5, QUICK_PING 1/s burst 3, REQUEST_KEYFRAME 1 per 5 s, packets 120/s, bytes 8 KB/s.
6. I6: `strike_limit` (20) strikes inside `strike_window_ms` (60 s) send `ADMIN_NOTICE(KICK)` and close; the 60 s
   `REFUSE(RATE_LIMIT)` ban and the `/report` are ServerSession's.
7. I7: time is caller-supplied integer milliseconds; the link reads no clock, so it replays identically under `LocalTransport`.
8. I8: a command taken from the link carries `player = slot`; `taken_seqs[i]` is the wire seq of the i-th command of the latest `take_commands`.
9. I9: a LOADED whose hash differs from `expected_map_hash` is a strike and leaves the link in LOADING.

ServerSession (NET-15; tests in parentheses):
1. S1: `tick()` runs the phases in `TickBudget.Phase` order, every phase marked once per tick, so `export()` carries every
   phase (`test_server_session.gd` phase timings). Signal handlers only gate and queue (I1); the sim sees work only in
   COMMANDS / INPUTS, peers in connection order, so a LocalTransport run replays identically.
2. S2: the AiDriver is attached with `set_ai_hook` once in `_init` and is called only from inside `SimWorld.step()` (phase
   SIM); `add_bot` forwards to `AiDriver.add_bot` with the profile id (R0 C2-04, A-181; the session binds the content's
   profiles) and records `bot_slot` / `bot_tier`; a bad slot or unknown difficulty is `Log.error` with no call and no change (the spy driver test).
3. S3: one `prepare_tick` and one `Interest.begin_tick` per new world tick; nothing is encoded for a tick that did not advance.
4. S4: channel-3 order per peer and tick: ENTITY_META -> KEYFRAME -> TEAM_DETAIL(FULL) (scope ALL only; ROSTER_REPAIR has
   none after it) -> POSSESSED for new roster entries -> RELEASED -> POSSESS_ACK -> EVENTS -> ROSTER_REMOVE. META covers every record index of the
   KEYFRAME (R0 B.19 A-101), so the client applies it on arrival without a MISSING_ROSTER hold; no SNAPSHOT goes to a peer
   in its keyframe's tick. The join KEYFRAME is held to the peer's first tier-C tick of its interest schedule, at most one
   tier-C period (`InterestClient.c_period`) after LOADED, so it carries the whole interest set. Pre-join rule: until that
   KEYFRAME nothing is sent to the peer on any channel and it has no interest state (no assignment, no roster entry, no
   META, no POSSESSED, no ROSTER_REMOVE); the join tick sends META for exactly the KEYFRAME's indices, then the KEYFRAME,
   TEAM_DETAIL(FULL), MATCH_STATE(PLAYING) once, then POSSESSED / POSSESS_ACK / EVENTS. After the join the peer's Roster, its
   InterestClient roster and the client's roster hold the same indices (`test_server_session_join.gd`, join phases 0-14).
   An INTEREST_HINT pumped before LOADED is kept across `ServerPeer.begin_play`.
5. S5: every frame row is filled by `set_entity`, then `set_barrel(i, NetDefs.barrel_byte(def_id, elevation))` with
   NetDefs of the ContentSet the clients load; elevation = `SimView.barrel_elevation(id)` for a def with a barrel, 0.0
   otherwise (barrel_byte is -1 there: no byte) (net N11, R0 B.32 A-156; zero MALFORMED with a slewed Crawler on every
   client, `test_server_session_pilot.gd`).
6. S6: the possessed unit's PilotBlock: boost_state = `PilotBlock.boost_byte(phase, remaining01)`, remaining01 = the boost
   timer's remaining fraction while ACTIVE, `max(LocalSimView.boost_cooldown01, 1/63)` while COOLDOWN, so the client never
   reads 0 mid-COOLDOWN and stays within 1/63 of the sim (GD-46 follow-up). `towing` (dock_state byte bit 7) = the ship's
   `F_TETHERED` (it tows >= 1 wreck; Salvage tows only, never cargo), R0 A-178, `test_towing_bit.gd`.
7. S7: possession epoch: +1 (u16) per POSSESSED of a slot, the slot's InputBuffer restarts on it; a PILOT_INPUT is applied
   for a possessing PLAYING slot only when its input for tick + 1 arrived (a silent pilot is the sim's, H4); PILOT_INPUT
   never arrives as a COMMAND (REJECTED_MALFORMED). POSSESS / RELEASE / REQUEST_POSSESS / HANDOVER and every rejection
   answer COMMAND_RESULT.
8. S8: `ReplayWriter.record_tick(codec, tick, Interest.all_ids, roster, events, shots)` with the tick's ShotHarvest buffer
   (NET-51: recordings carry FrameType.PROJECTILES).
9. S9: HELLO: a version other than `Protocol.PROTOCOL_VERSION` -> REFUSE(VERSION); a set `content_hash` that differs ->
   CONTENT_HASH; phase >= ENDED -> MATCH_ENDED; SPECTATOR -> `spectator/MODULE.md`; ADMIN or no free seat -> MATCH_FULL; else WELCOME with a
   free human seat (`claim_seat`). With `tokens` set the HELLO needs a valid JoinToken, which names the seat (`token/MODULE.md`).
10. S10: `ServerMain.start` never ticks a session without a `tokens` verifier holding usable keys: `Log.error`, exit
    `EXIT_NO_KEYS`, no listener added; there is no bypass (`test_server_session_token.gd`). Offline and listen hosts do not use `ServerMain`.

ProtocolValidator (NET-16; `test_protocol_validator.gd`, `test_protocol_validator_link.gd`):
1. V1: `check` runs in `ServerIngress._command` before `apply_command`; only ACCEPTED reaches the sim, its `strikes` go to
   `ClientLink.add_strike`, and a REJECTED_PLACEMENT from the sim still carries `Build.Reject` in COMMAND_RESULT.detail (no strike).
2. V2: strike rows: V-ANY (wrong player, tick outside [tick - 90, tick + 30], PILOT_INPUT as COMMAND, payload > 256 B), layout
   errors of ORDER / BUILD / SET_ADJUTANT / SURRENDER, a foreign-team target (V-OWN, V-POS), a foreign unit in an ORDER,
   a class-illegal or reserved order kind, a point outside [RELIEF_MIN, CEILING_HARD], a HANDOVER to a slot with no accepted request on that entity, DEBUG on a remote link.
   Never struck: a REQUEST_POSSESS / HANDOVER on an enemy unit (NO_RIGHTS), a stale (expired or pilot-changed) request, wrong phase, dead ids, teammate cancel of a connected owner's item, stale ghosts, queue overflow, placement
   rejections, V-ADJ policy refusals, an expired request.
3. V3: owner-only cancel: CANCEL_BUILD by `SimView.owner`, CANCEL_PRODUCE by `Production.queuer`; a teammate only when that
   player is disconnected, eliminated or a bot (R0 C3-08). V-ORD kinds come from `order_rules.json` through `OrderRules`
   (towers ATTACK / HOLD / GUARD); ATTACK needs a visible target or a `GhostMemory` contact < `ghost_timeout_s` old.
4. V4: V-REQ records come only from sim-accepted requests (`on_accepted`) and are pruned on death, pilot change and expiry; the queue bound is `economy.queue_max` (5) after adding; the request TTL is `rules.request_ttl_s` (10 s); both from defs.
5. V5: V-INP: reserved bytes 5-6 / `tick_lo` / epoch faults are `InputBuffer` rejections; `input_strikes` forwards one strike per
   100 of them to the link. Possessable class, spectator status, caps, cost and tech stay with the sim.

## Data owned

Per-link token buckets, the 60 s strike journal, and the command / control / input queues (bounded: `control_queue_max`
newest-dropped, `input_queue_max` oldest-dropped; commands are bounded by the command bucket). Reads `rules.json`
(`command_rate_per_s`, `command_burst`) and `match_rules.json` (`load_timeout_s`) only through `LinkLimits.from_defs`.
The other limits are transport policy (not sim state) with 04 citations in `link_limits.gd`.
ServerSession: seats and bots, per-slot possession and epoch, one ServerPeer per connection (BaselineStore, InterestClient,
the Roster the client holds, KeyframePolicy, RollingRefresh, InputBuffer), the authoritative Roster and the per-slot
caches of FrameFiller, the TickBudget rings. Wire constants only (04 s2.3 sizes, s12.2 ports, the 15-tick TEAM_STATE
stagger); no sim constant.

## Events emitted / consumed

None (no signals; ServerSession polls `state`). A defeated team's players watch in place (NET-70, `TeamOut`). Consumes `Transport.connected` / `disconnected` / `packet` (ServerSession
creates, closes and feeds links) and drains `SimWorld.drain_events()` once per tick (POSSESSED / RELEASED keep the
possession table, MATCH_END sets phase ENDED; everything is routed by EventRouter).

## Performance budget

Not on a sim hot path. `on_packet` is O(1) per packet (a few bucket takes, one id lookup) plus one decode for COMMAND;
8 links x 120 packets/s is < 1,000 calls/s. `strikes_recent` is O(strikes in window <= 20).
ServerSession: phases INTEREST + SNAPSHOTS + EVENTS + REPLAY are the 03 s4.2 row 12 (4.0 ms p95 for 8 clients, R0 B.7);
bandwidth 04 s4.6 (30 KB/s per client cap). NET-15 dev box (`bench_server_session.tscn`, ServerCanon: 04 s4.5 counts on
the perf_tick world, ~1,275 rows, 8 clients with a Tactical hint each, 300 ticks): fill 5.3 / prepare 8.0 / begin_tick 0.5
/ shots 0.3 / assign x 8 1.2 ms p50, snapshots 8.2, events 0.6 ms p50, row 12 p95 29.9 ms (this box is ~3.4x slower than
NET-49's; the pinned-runner gate is NET-64 / TA-42); 285 B per client tick = 8.5 KB/s payload per client, largest packet
1,198 B. FrameFiller caches the rotation (fwd / up unchanged) and hp01 (raw hp unchanged) per slot: fill 13.2 -> 4.4 ms
with the same bytes (5.3 ms with the S5 barrel call on every row).

## Test entry points

`godot/test/net/server/test_client_link.gd` (handshake, timeouts, queues, strikes, `HelloMsg`, `LinkLimits`),
`godot/test/net/server/test_link_rates.gd` (every 04 s11.4 rate row), `godot/test/net/server/test_token_bucket.gd`.
NET-15: `test_server_session.gd` (join order META -> KEYFRAME -> TEAM_DETAIL(FULL) with no hold, ROSTER_REPAIR, AI only in
step + add_bot, phase timings, refusals, replay PROJECTILES), `test_server_session_join.gd` (anchored late joiner at every
join phase: A-101 order, single META / POSSESSED, rosters in step, hint kept), `test_server_session_pilot.gd` (slewed Crawler, boost cycle),
`test_server_session_canonical.gd` (8 clients, canonical scene, bytes), `test_tick_budget.gd`, `test_server_flags.gd`, NET-16: `test_protocol_validator.gd` (a positive and a negative case per row),
`test_protocol_validator_link.gd` (placement detail, 20-strike kick, INPUT strikes)
(+ main.tscn); helpers `server_rig.gd` (ServerRig), `server_canon.gd` (ServerCanon); bench `test/perf/bench_server_session.tscn`.

## How to add X (recipes for the cheapest tier)

A new rate row: add the `var` to `LinkLimits` with its 04 citation, add a `TokenBucket` to `ClientLink._init`, take from it in
`_route`, and add a positive and a negative case to `test_link_rates.gd`.
A control message: parse it in `ServerIngress._control` (exact size check, ignore on mismatch) and add a ServerRig case.
A per-tick message to clients: send it from `ServerFeed.send_world` (channel 2) or `route` (channel 3, after EVENTS) and
extend the S4 order test if it is on channel 3.

## Open items

- needs NET-12 / NET-13: the listeners `main.gd` opens.
- `ShotHarvest` derives shots from new ProjectileStore slots: weapon slot = local weapon def index, seed = slot low byte;
  a shot freed in its spawn tick is not sent. `needs sim`: a per-tick shot record with the mount slot would replace it.
