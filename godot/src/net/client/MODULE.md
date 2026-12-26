# net/client - MODULE.md

Contract for `godot/src/net/client/**`: the client session of the match plane (NET-17; 01 s9.4, 04 s2.2, s5.1, s5.6, s3.7,
R0 C1-23, C2-12, B.10 A-36, B.11 A-56, B.19 A-103). `net/MODULE.md` is at its 300-line cap, so this subsystem has its own
file (as `net/events`, `net/keyframe`). A change to "Public API", "Wire layout" or "Invariants" is a contract change:
contract tests first, same PR (ADR-11); `tools/gen_module_api.py --check` must pass; <= 300 lines (ADR-14).

| Field | Value |
|---|---|
| Responsibility | `ClientSession`: state machine, packet routing through the total decoders, clock (drift estimator, time dilation), complete-tick acks, PING; `NetSimView`: the `SimView` over replicated state, sampled at a fractional render tick (`NetPose`: interpolation, gravity-aware dead reckoning <= 3 ticks, stale flag, known blips never extrapolated); the session message codecs (HELLO, LOADED, PING, SNAPSHOT_ACK, WELCOME, REFUSE, MATCH_STATE, PONG, MATCH_END head) and TEAM_STATE (0x85). TEAM_DETAIL / PLAYER_STATUS decoding and storage: `net/team_detail/MODULE.md` (NET-39). Prediction runs inside `tick` (NET-18: `ClientSession.prediction`, contract in `net/predict/MODULE.md`; INPUT on channel 1, POSSESS_ACK / RELEASED / COMMAND_RESULT routed to it, the input-lead feed of 04 s5.1). Reconnect retry loop: `net/reconnect/MODULE.md` (NET-20). Not here: the server half (ServerSession NET-15). |
| Lane owner tier | Opus |
| May depend on | `core`, `content`; `net` (`Protocol`, `Codec`, `Roster`, `RosterSync`, `RosterCodec`, `SnapshotDecoder`, `BaselineStore`, `BaselineFrame`, `DeadReckon`, `PilotBlock`, `Transport`, `LocalTransport`, `LocalClock`, `KeyframeCodec`, `EventCodec`, `WireEvent`, `CommandCodec`), `net/team_detail` (`TeamDetailState`, `TeamDetailWire`, `TeamDetailCodec`, `PlayerStatusCodec`), `net/predict` (`Prediction`, `PossessAck`, `PossessCodec`, NET-18); named `sim` types `SimView`, `Command`, `PilotInput`, `Terrain` (A-27), `OrderSpec`, `TeamStateView`, `PlayerStateView` (A-111) |
| Must never touch | Nodes, `await`, `Thread`, `WorkerThreadPool` (web is single-threaded, 03 s11); other `sim` types (`EntityStore` / `Spatial` constants are mirrored and pinned by `test_net_sim_view.gd`); `server/`, `presentation`, `ui` |
| Autoloads used | None |
| Status | implemented (NET-17; TEAM_DETAIL accessors NET-39) |

## Public API

```gdscript
class_name ClientSession extends RefCounted           # net/client/client_session.gd (01 s9.4 signatures reproduced, extended)
enum State { CONNECTING, LOADING, PLAYING, RECONNECTING, ENDED }
signal state_changed(state: int)
const ACK_EVERY_TICKS: int; const PING_EVERY_TICKS: int   # 3 (SNAPSHOT_ACK 10/s), 30 (PING 1/s)
var state: int; var local_player: int; var team: int; var phase: int; var welcome: WelcomeInfo; var clock: ClientClock; var roster_sync: RosterSync
var decoder: SnapshotDecoder; var keyframes: KeyframeCodec; var refuse_reason: int; var end_reason: int; var events: Array[WireEvent]; var pilot_input: PilotInput
var prediction: Prediction; var predict_us: int        # NET-18: the possessed unit's prediction; time of its last update (03 s10.2 row share)
var command_results: Array[Vector3i]                  # this tick's COMMAND_RESULTs (seq, Protocol.ResultCode, detail); non-ACCEPTED = refused
var match_result: MatchEndInfo                        # the whole MATCH_END once it arrived, else null
var ticks: int; var last_tick_us: int; var packets_in: int; var dropped: int; var malformed: int; var snapshots_ok: int; var held: int; var keyframes_applied: int; var acks_sent: int; var last_ack: int
func _init(transport: Transport, player: int) -> void
func configure(content: ContentSet, terrain: Terrain) -> void;  func configure_defs(defs: NetDefs, terrain: Terrain) -> void
func hello(content_hash: PackedByteArray, join_token: PackedByteArray, platform: int, input_class: int, role: int) -> bool   # sent on connect
func mark_loaded(map_hash: PackedByteArray) -> void    # LOADED: the app's call once its view is warm (net/lobby); kept while RECONNECTING
func pick_doctrine(doctrine: int, lock: bool) -> void   # DOCTRINE_PICK (NET-46); doctrine indexes content.doctrines
var lobby: ClientLobby                                 # NET-46: the doctrine pick (net/lobby); new after a reconnect WELCOME
func tick() -> void                                    # 30 Hz: poll, route, clock, acks, ping, view().sample(render_tick()), input-lead feed, prediction.update + INPUT
func view() -> NetSimView;  func render_tick() -> float;  func ack_tick() -> int;  func now_ms() -> float
func send_command(cmd: Command) -> int;  func set_pilot_input(input: PilotInput) -> void
# send_command: the seq its COMMAND_RESULT names (`command_results`.x), -1 when nothing was sent (ENDED, null, unencodable)
func spectate(entity: int) -> void   # SPECTATE_FOLLOW (0 = free camera); a spectator also takes SNAPSHOT on CH_EVENTS (NET-26)
func team_out() -> bool             # PLAYER_STATUS TEAM_OUT of the own slot (A-209): spectate only
func set_interest_hint(camera_tier: int, focus_cell: int, altitude_m: int, radius_m: int) -> void   # INTEREST_HINT (A-212): sent on change, <= 5/s, again after a WELCOME
func leave(reason: int = Protocol.LeaveReason.TO_MENU) -> void   # sends LEAVE when connected, then ENDED
var reconnect: ClientReconnect                        # NET-20: retry loop, `net/reconnect/MODULE.md`
func attach(transport: Transport) -> void             # NET-20: swap the transport (the old one is closed)
func set_credentials(session_id: int, secret: PackedByteArray) -> void   # a restarted client's reconnect HELLO
func receive(channel: int, bytes: PackedByteArray) -> void   # transport packet entry; the fuzz entry; never throws

class_name MatchEndCodec extends RefCounted           # net/client/match_end_codec.gd: total decoder of the whole MATCH_END
const NO_WINNER: int; const TEAMS_MAX: int; const PLAYERS_MAX: int; const ROW_FIXED_BYTES: int; const PILOT_CLASSES: int   # 255; 8; 8; 44; 5
static func decode(b: PackedByteArray, out: MatchEndInfo) -> bool
class_name MatchEndInfo extends RefCounted            # net/client/match_end_info.gd
var winner_team: int; var reason: int; var tick: int; var result_hash: PackedByteArray; var structure_value: PackedInt64Array; var players: Array[MatchEndRow]
class_name MatchEndRow extends RefCounted             # net/client/match_end_row.gd
var slot: int; var score_pilot: int; var score_commander: int; var kills: int; var deaths: int; var structures_built: int; var structures_destroyed: int
var manual_landings: int; var sorties: int; var ore_mined: int; var ore_spent: int; var ice_delivered: int; var pilot_time_s: PackedInt32Array; var medals: PackedByteArray

class_name ClientRoute extends RefCounted             # net/client/client_route.gd: the session's message routing, one per session
func route(s: ClientSession, id: int, b: PackedByteArray) -> void   # a message receive() let through
func replay_held(s: ClientSession) -> void      # held snapshot records whose ENTITY_META arrived

class_name ClientClock extends RefCounted             # net/client/client_clock.gd (04 s5.1)
const INTERP_DELAY_TICKS: int; const INPUT_LEAD_TICKS: int; const DRIFT_ALPHA: float; const RTT_ALPHA: float   # 3, 1, 0.05, 0.2
const DILATION_MAX: float; const DILATION_GAIN: float; const RESYNC_MS: float; const EARLY_TICKS: int; const LEAD_MAX: float   # 0.05, 0.1, 500, 6, InputBuffer.WINDOW_FUTURE
# 04 s5.1: INTERP_DELAY_TICKS, INPUT_LEAD_TICKS, DRIFT_ALPHA, DILATION_MAX, RESYNC_MS, EARLY_TICKS; NET-17 choices (not in 04): RTT_ALPHA, DILATION_GAIN
var tick_ms: float; var synced: bool; var offset: float; var clock: float; var rate: float; var rtt_ms: float; var lead: float; var samples: int; var resyncs: int
func _init(tick_hz: int = 30) -> void;  func reset() -> void;  func feed_lead() -> void   # 04 s5.1 input lead from RTT
func observe(server_tick: int, now_ms: float) -> void;  func observe_rtt(rtt: float) -> void;  func estimate(now_ms: float) -> float
func advance(now_ms: float) -> void;  func stalled(now_ms: float) -> bool;  func render_tick() -> float;  func input_tick() -> int;  func note_input_timing(late_inputs: int, early_ticks: int) -> void

class_name NetSimView extends SimView                 # net/client/net_sim_view.gd (04 s5.6, s3.7); every SimView accessor overridden except the ones listed below
const K_STRUCTURE: int; const K_SHIP: int; const K_GROUND: int; const K_WRECK: int; const F_ALIVE: int; const F_DOCKED: int; const F_POSSESSABLE: int; const F_TETHERED: int   # EntityStore mirrors
const MASK_PROJECTILE: int; const BOOST_MASK: int; const SERVICE_DOCKED: int; const BYTE_MAX: float; const FUEL_DS: float; const NONE: int; const TEAMS: int; const SHOT_STRIDE: int; const SHOT_TEAM: int
var team_id: int; var slot_id: int; var possessed_index: int; var render_tick: float; var stale: bool; var team_wire: TeamStateWire; var pose: NetPose; var tow: NetTow; var detail: TeamDetailState; var players: NetPlayers
var roster: Roster; var decoder: SnapshotDecoder; var defs: NetDefs; var terrain: Terrain
func _init(roster_ref: Roster, decoder_ref: SnapshotDecoder) -> void;  func bind(net_defs: NetDefs, map_terrain: Terrain) -> void
func sample(at_render_tick: float) -> void            # R0 C2-12 signature
func reset_state() -> void                            # NET-20: a new connection; defs, terrain, field capacities stay
var shots: NetShots                                   # NET-67: the PROJECTILE_BATCH shots (no EntityId, not in SimView)
func read_shots(out_pos: PackedVector3Array, out_vel: PackedVector3Array, out_info: PackedInt32Array) -> int;  func read_bursts(out_pos: PackedVector3Array) -> int   # info rows (SHOT_STRIDE): shooter roster index, seed, spawn tick, team, projectile def (SHOT_PROJECTILE)
func on_team_message(b: PackedByteArray, at_tick: int) -> bool   # TEAM_STATE / TEAM_DETAIL / PLAYER_STATUS
func set_possessor(index: int, player: int) -> void;  func set_team_state(w: TeamStateWire) -> void
func on_roster_remove(index: int) -> void             # NET-63: ROSTER_REMOVE ends the removed wreck's pair / voids a removed ship's count
func on_tow(wreck_index: int, ship_index: int, tethered: bool, at_tick: int) -> void   # NET-63: TETHERED / UNTETHERED / WRECK_SALVAGED / wreck DEATH from ClientSession, applied by sample
func link(id: int) -> int                             # a wreck's towing ship (TETHERED pair); ship <-> pad from DOCKED / LAUNCHED and own-team TEAM_DETAIL pads (A-116); else 0
func team_flags(t: int) -> int;  func team_flags_known(t: int) -> bool;  func own_index() -> int;  func flags_byte(i: int) -> int   # NET-62: the sampled flags byte (was private, NetOwnReads.dock_state reads it)
func unknown(id: int) -> bool;  func field_unknown(id: int, accessor: StringName) -> bool   # 04 s3.7 unknown bit: any field / one accessor (NetUnknown)
func index_of(id: int) -> int;  func entry_of(id: int) -> int;  func live(i: int) -> bool;  func id_at(i: int) -> int   # roster index of a live unit / structure / wreck id (-1); of any live id incl. projectile entities (A-112); replicated entry; EntityId of an index
func alive(id: int) -> bool;  func pos(id: int) -> Vector3;  func vel(id: int) -> Vector3;  func basis(id: int) -> Basis;  func def_id(id: int) -> int;  func owner(id: int) -> int;  func team(id: int) -> int
func hp01(id: int) -> float;  func fuel01(id: int) -> float;  func ammo(id: int) -> int;  func bombs(id: int) -> int;  func rockets(id: int) -> int;  func control_state(id: int) -> int;  func possessor(id: int) -> int
func ai_tag(id: int) -> int;  func flags(id: int) -> int;  func radius(id: int) -> float;  func def_kind(id: int) -> int;  func boost_state(id: int) -> int;  func boost_cooldown01(id: int) -> float;  func flip_cooldown01(id: int) -> float;  func dock_state(id: int) -> int
func service_progress(id: int) -> Vector3;  func service_state(id: int) -> int;  func barrel_elevation(id: int) -> float;  func shield01(id: int) -> float;  func wreck_ore(id: int) -> float;  func incoming_rockets(id: int) -> int;  func tick() -> int;  func match_clock_s() -> float;  func terrain_height(dir: Vector3) -> float
func ships() -> PackedInt32Array;  func structures() -> PackedInt32Array;  func wrecks() -> PackedInt32Array;  func visible_ids(t: int) -> PackedInt32Array;  func visible_to(t: int, id: int) -> bool
func visible_enemy_ships(t: int, out: PackedInt32Array) -> int;  func ids_in_cell(cell: int) -> PackedInt32Array;  func ids_near(p: Vector3, r: float, mask: int) -> PackedInt32Array;  func projectiles_near(p: Vector3, r: float, team_mask: int) -> PackedInt32Array
func nearest_friendly_pad(id: int) -> int;  func tech_available(t: int, d: int) -> bool;  func stockpile(t: int) -> Vector3;  func stockpile_cap(t: int) -> Vector2i;  func power_balance(t: int) -> Vector2;  func unit_count(player: int) -> int
func read_poses(ids: PackedInt32Array, out_pos: PackedVector3Array, out_rot: PackedVector4Array) -> int   # R0 B.11 A-56 over the sampled mirror
func order_head(id: int) -> OrderSpec;  func pending_order(id: int) -> OrderSpec;  func order_issuer(id: int) -> int;  func pad_occupant(pad: int) -> int;  func pad_queue(pad: int) -> PackedInt32Array
func production_queue(factory: int) -> PackedInt32Array;  func production_progress01(factory: int) -> float;  func auto_replenish_target(player: int, d: int) -> int;  func supply01(id: int) -> float
func field_remaining(node: int) -> int;  func player_score(slot: int) -> Vector2i;  func team_state(t: int) -> TeamStateView;  func player_state(slot: int) -> PlayerStateView
# inherited SimView defaults (not received, 04 s5.6 / s3.7): overlay, cargo, cargo_kind, path_grid_version,
#   landing_grade_last, team_owed (GD-57, A-169), match_arc, match_phase
class_name NetGround extends RefCounted               # net/client/net_ground.gd (NET-67): Collision._ground's results, skipping segments above the block maxima
var samples: int;  const BLOCK: int; const SEGMENT_M: float; const LONGEST: int;  func advance(terrain: Terrain, t: ShotTracker, i: int, to: int, pr: float, dt: float) -> void
class_name NetShots extends RefCounted                # net/client/net_shots.gd (NET-67): launches shots at the render tick, ends them on the ground
var tracker: ShotTracker;  var ground: NetGround;  const MAX_BURSTS: int;  func step(v: NetSimView) -> void;  func read(v: NetSimView, out_pos: PackedVector3Array, out_vel: PackedVector3Array, out_info: PackedInt32Array) -> int;  func read_bursts(out_pos: PackedVector3Array) -> int
class_name ClassFlags;  static func bit(defs: NetDefs, def_id: int, slot: int, cargo: float, sim_flags: int, dome_up: bool = false) -> int   # net/client/class_flags.gd (NET-63): flags bit 6 per def class; NET-66: a dome def = shield up

class_name NetTow extends RefCounted                  # net/client/net_tow.gd (NET-63): wreck <-> ship pairs from the tow events, stamped and applied at the render tick
const NONE: int; const UNSEEN: int; const QUEUE_MAX: int
func _init(roster: Roster) -> void
static func is_wreck_index(i: int) -> bool
func queue(wreck: int, ship: int, on: bool, at_tick: int) -> void;  func apply(render_tick: float) -> void
func on_remove(i: int) -> void
func pair_of(w: int) -> int;  func tows(s: int) -> bool;  func tethered(i: int, flag_b: int) -> bool;  func link_unknown(w: int, flag_b: int) -> bool
class_name NetUnknown                                 # net/client/net_unknown.gd; static: which accessor of which entity is not received
const NEVER: PackedStringArray; const PENDING: PackedStringArray; const DETAIL: PackedStringArray; const CARRIED: PackedStringArray; const PILOT: PackedStringArray
static func field(v: NetSimView, i: int, accessor: StringName) -> bool;  static func any_carried(v: NetSimView, i: int) -> bool

class_name NetTeamReads                               # net/client/net_team_reads.gd (NET-39); static TEAM_DETAIL / TEAM_STATE / player reads
static func order_head(v: NetSimView, id: int) -> OrderSpec;  static func pending_order(v: NetSimView, id: int) -> OrderSpec;  static func order_issuer(v: NetSimView, id: int) -> int
static func pad_occupant(v: NetSimView, pad: int) -> int;  static func pad_queue(v: NetSimView, pad: int) -> PackedInt32Array;  static func production_queue(v: NetSimView, factory: int) -> PackedInt32Array
static func production_progress01(v: NetSimView, factory: int) -> float;  static func auto_replenish_target(v: NetSimView, player: int, def_id: int) -> int;  static func supply01(v: NetSimView, id: int) -> float
static func field_remaining(v: NetSimView, node: int) -> int;  static func player_score(v: NetSimView, slot: int) -> Vector2i;  static func linked_index(v: NetSimView, i: int) -> int;  static func link(v: NetSimView, id: int) -> int
static func team_state(v: NetSimView, t: int, out: TeamStateView) -> TeamStateView;  static func player_state(v: NetSimView, slot: int, out: PlayerStateView) -> PlayerStateView

class_name NetPlayers extends RefCounted              # net/client/net_players.gd (NET-39): the player table (WELCOME, PLAYER_STATUS, POSSESSED)
const SLOTS: int
var listed: PackedByteArray; var kind: PackedInt32Array; var team: PackedInt32Array; var doctrine: PackedInt32Array; var status: PackedInt32Array; var status_tick: PackedInt32Array; var possessed: PackedInt32Array
func _init() -> void;  func clear() -> void;  func set_welcome(w: WelcomeInfo) -> void;  func on_status(slot: int, value: int, at_tick: int, flags: int = 0) -> void;  func set_possessed(index: int, player: int) -> void

class_name NetDefReads extends RefCounted             # net/client/net_def_reads.gd: def-scaled reads moved out of NetSimView
func _init() -> void;  func barrel_elevation(v: NetSimView, id: int) -> float;  func shield01(v: NetSimView, id: int) -> float
static func hp01(v: NetSimView, id: int) -> float;  static func flags(v: NetSimView, id: int) -> int;  static func wreck_ore(v: NetSimView, id: int) -> float

class_name NetLiveLists extends RefCounted            # net/client/net_live_lists.gd: per-kind roster indices, rebuilt on Roster.entity_revision
var ships: PackedInt32Array; var structures: PackedInt32Array; var wrecks: PackedInt32Array
func refresh(v: NetSimView) -> void;  static func ids(v: NetSimView, indices: PackedInt32Array) -> PackedInt32Array

class_name NetRosterQueries                           # net/client/net_roster_queries.gd; static roster walks of NetSimView's list accessors
static func of_kinds(v: NetSimView, mask: int) -> PackedInt32Array;  static func visible_ids(v: NetSimView, t: int) -> PackedInt32Array
static func enemy_ships(v: NetSimView, t: int, out: PackedInt32Array) -> int;  static func in_cell(v: NetSimView, cell: int) -> PackedInt32Array
static func near(v: NetSimView, p: Vector3, r: float, mask: int) -> PackedInt32Array;  static func nearest_pad(v: NetSimView, i0: int) -> int;  static func tech_available(v: NetSimView, t: int, d: int) -> bool
const PROJECTILE_KIND_BIT: int;  static func projectiles_near(v: NetSimView, p: Vector3, r: float, team_mask: int) -> PackedInt32Array;  static func read_poses(v: NetSimView, ids: PackedInt32Array, out_pos: PackedVector3Array, out_rot: PackedVector4Array) -> int   # 4 (MASK_PROJECTILE = 1 << 4); A-112

class_name NetOwnReads extends RefCounted             # net/client/net_own_reads.gd (NET-62); static own-unit pilot-block + TEAM_STATE reads NetSimView delegates to
static func fuel01(v: NetSimView, id: int) -> float;  static func ammo(v: NetSimView, id: int) -> int;  static func bombs(v: NetSimView, id: int) -> int;  static func rockets(v: NetSimView, id: int) -> int
static func incoming_rockets(v: NetSimView, id: int) -> int;  static func boost_state(v: NetSimView, id: int) -> int;  static func boost_cooldown01(v: NetSimView, id: int) -> float;  static func flip_cooldown01(v: NetSimView, id: int) -> float
static func dock_state(v: NetSimView, id: int) -> int;  static func service_progress(v: NetSimView, id: int) -> Vector3  # NetSimView.flags_byte(i) is now public (was _flags_byte)
static func stockpile(v: NetSimView, t: int) -> Vector3;  static func stockpile_cap(v: NetSimView, t: int) -> Vector2i;  static func power_balance(v: NetSimView, t: int) -> Vector2;  static func unit_count(v: NetSimView, player: int) -> int

class_name NetPose extends RefCounted                 # net/client/net_pose.gd: the sampled mirror (lazy per entry, cached per record)
const EXTRAP_MAX_TICKS: int; const ALPHA_EPS: float; const NOT_YET: int  # 3 (100 ms); 1e-4 (a render tick this close to a frame shows that frame); 0x7FFFFFFF
var render_tick: float; var tick_a: int; var tick_b: int; var alpha: float; var newest: int; var eval_tick: float; var extrapolating: bool; var stale: bool
var generation: int; var computed: int; var converted: int; var store: BaselineStore; var roster: Roster; var decoder: SnapshotDecoder; var gravity_def: PackedByteArray; var gravity: float; var dt: float
func _init(baseline: BaselineStore, roster_ref: Roster) -> void;  func sample(r: float) -> void;  func frame() -> BaselineFrame;  func present(i: int) -> bool
func pose_into(i: int, out_pos: PackedVector3Array, out_rot: PackedVector4Array, k: int) -> void
func pos_of(i: int) -> Vector3;  func vel_of(i: int) -> Vector3;  func rot_of(i: int) -> Vector4;  func has_ori(i: int) -> bool;  func is_blip(i: int) -> bool
var at_pos: Vector3; var at_vel: Vector3; var at_rot: Vector4;  func evaluate_at(i: int, t: int) -> bool   # NET-67: the state the frame of tick t holds
static func fine_to_world(fine: int, cell: int) -> Vector3;  static func canonical(q: Quaternion) -> Quaternion

class_name NetDefs extends RefCounted                 # net/client/net_defs.gd: per-def tables from a ContentSet (base defs)
var tick_hz: int; var gravity: float; var hp: PackedFloat32Array; var fuel_s: PackedFloat32Array; var radius: PackedFloat32Array; var possessable: PackedByteArray; var pad: PackedByteArray; var gravity_def: PackedByteArray; var kind: PackedInt32Array
var barrel_def: PackedByteArray; var barrel_lo: PackedFloat64Array; var barrel_hi: PackedFloat64Array   # NET-61: BarrelSlew's def rule, radians
var shot_speed: PackedFloat32Array; var shot_life: PackedInt32Array; var shot_max_life: int; var shot_def: PackedInt32Array   # NET-67: per weapon local index, ticks
var hauler: PackedByteArray                           # NET-63: 1 = ship def with cargo_ice or tow_slots (ClassFlags)
var factory: PackedByteArray; var tower: PackedByteArray; var extractor: PackedByteArray; var unit_defs: PackedInt32Array; var doctrine_ids: PackedStringArray   # NET-39
var dome: PackedByteArray                             # NET-66: 1 = structure def with a `shield` / `integrated_shield` block (ClassFlags)
var held_def: PackedByteArray                         # NET-66: 1 = barrel def or dome def (the def-gated tier-A byte; SnapshotDecoder.barrel_def, FrameFiller)
func barrel_byte(def_id: int, e: float) -> int;  func barrel_rad(def_id: int, held: int) -> float   # -1 no barrel (SnapshotFrame.set_barrel); 0.0 when not held
func _init(content: ContentSet = null) -> void;  func valid(def_id: int) -> bool;  func kind_of(def_id: int, slot: int) -> int;  func requires_of(def_id: int) -> PackedInt32Array

class_name TeamStateWire extends RefCounted           # net/client/team_state_wire.gd: one TEAM_STATE as wire integers
var tick: int; var ore: int; var ice: int; var ore_cap: int; var ice_cap: int; var power_supply: int; var power_demand: int; var unit_cap: int; var structure_cap: int; var flags: int
var member_slot: PackedInt32Array; var member_units: PackedInt32Array; var member_structures: PackedInt32Array
func copy_from(o: TeamStateWire) -> void;  func member_index(slot: int) -> int;  func add_member(slot: int, units: int, structures: int) -> void

class_name TeamStateCodec                             # net/client/team_state_codec.gd; static
const FIXED_BYTES: int; const MEMBER_BYTES: int; const MEMBERS_MAX: int; const FLAGS_MASK: int; const SLOTS: int   # 31 5 8 0x0F 8
static func encode(w: TeamStateWire) -> PackedByteArray   # empty when out of range
static func decode(b: PackedByteArray, out: TeamStateWire) -> bool;  static func valid(b: PackedByteArray) -> bool;  static func tick_of(b: PackedByteArray) -> int
class_name WelcomeInfo extends RefCounted             # net/client/welcome_info.gd
var conn_id: int; var slot: int; var team: int; var session_id: int; var secret: PackedByteArray; var tick: int; var server_ms: int; var map_id: String; var map_hash: PackedByteArray; var config: PackedByteArray
var player_slot: PackedInt32Array; var player_team: PackedInt32Array; var player_kind: PackedInt32Array; var player_doctrine: PackedInt32Array; var player_input: PackedInt32Array; var player_name: PackedStringArray
func add_player(p_slot: int, p_team: int, kind: int, doctrine: int, input_class: int, p_name: String) -> void;  func clear_players() -> void
class_name SessionCodec                               # net/client/session_codec.gd; static
const HELLO_FIXED_BYTES: int; const TOKEN_MAX: int; const WELCOME_FIXED_BYTES: int; const MAP_ID_MAX: int; const CONFIG_MAX: int; const NAME_MAX: int; const PLAYERS_MAX: int   # 67 160 37 64 256 24 8
const PONG_BYTES: int; const PING_BYTES: int; const ACK_BYTES: int; const MATCH_STATE_BYTES: int; const REFUSE_FIXED_BYTES: int; const REFUSE_TEXT_MAX: int; const MATCH_END_HEAD_BYTES: int   # 13 5 7 9 5 120 39
static func encode_hello(content_hash: PackedByteArray, join_token: PackedByteArray, build: int, platform: int, input_class: int, role: int, session_id: int = 0, secret: PackedByteArray = PackedByteArray()) -> PackedByteArray
static func encode_interest_hint(camera_tier: int, focus_cell: int, altitude_m: int, radius_m: int) -> PackedByteArray;  static func encode_loaded(map_hash: PackedByteArray) -> PackedByteArray;  static func encode_spectate_follow(entity: int) -> PackedByteArray;  static func encode_ping(client_ms: int) -> PackedByteArray;  static func encode_snapshot_ack(ack_tick: int, keyframe_seq: int) -> PackedByteArray
static func encode_pong(client_ms: int, server_tick: int, server_ms: int) -> PackedByteArray;  static func decode_pong(b: PackedByteArray, out: PackedInt64Array) -> bool
static func encode_match_state(phase: int, tick: int, countdown_ticks: int, loaded_mask: int) -> PackedByteArray;  static func decode_match_state(b: PackedByteArray, out: PackedInt64Array) -> bool
static func encode_refuse(reason: int, server_version: int, text: String) -> PackedByteArray;  static func decode_refuse(b: PackedByteArray, out: PackedInt64Array) -> bool
static func decode_match_end_head(b: PackedByteArray, out: PackedInt64Array) -> bool
static func encode_welcome(w: WelcomeInfo) -> PackedByteArray;  static func decode_welcome(b: PackedByteArray, out: WelcomeInfo) -> bool;  static func utf8_ok(b: PackedByteArray, from: int, to: int) -> bool
static func utf8_clip(text: String, max_bytes: int) -> PackedByteArray   # NET-23: cut at a character boundary; every wire-text encoder
```
## Wire layout

04 s2.3 rows, little-endian. HELLO: id, protocol_version u16, content_hash 32, join_token bytes8 (<= 160), client_build u32,
platform u8, input_class u8, role u8, reconnect_session_id u64, reconnect_secret 16 (zeros if none). LOADED: id, map_hash 32.
PING: id, client_ms u32. SNAPSHOT_ACK: id, ack_tick u32 (the newest complete tick, A-36), ack_keyframe_seq u16. PONG: id,
client_ms u32, server_tick u32, server_ms u32. MATCH_STATE: id, phase u8 (`SessionPhase`), tick u32, countdown_ticks u16,
loaded_mask u8. REFUSE: id, reason u8 (`RefuseReason`), server_version u16, text str8 (<= 120). WELCOME: id, conn_id u16, slot u8
(0-7, 255 spectator), team u8, session_id u64, reconnect_secret 16, tick u32, server_ms u32, map_id str8 (<= 64), map_hash 32,
config bytes16 (<= 256, opaque MatchConfig), player_count u8 (<= 8), players[] x (slot u8 0-7, team u8, kind u8 `PlayerKind`,
doctrine u8, input_class u8, name str8 <= 24); <= 700 B. MATCH_END: the head (winner u8, reason u8 `MatchEndReason`, tick u32,
result_hash 32) ends the session; `MatchEndCodec` decodes the whole message into `match_result` (a bad tail: none, counted). Wire text (map_id, names, REFUSE text) must be UTF-8 without NUL.
TEAM_STATE (channel 2, <= 72 B): id, tick u32 (> 0), ore, ice, ore_cap, ice_cap u32, power_supply, power_demand, unit_cap,
structure_cap u16, flags u8 (TeamStateView bits: CORE_EXPOSURE 1, LOW_POWER 2, CORE_SHIELD_UP 4 (GD-38), SPEND_LOCK_ACTIVE 8;
bits 4-7 zero), member_count u8 (0-8), members[] x (slot u8 0-7 unique, unit_count u16, structure_count u16): 31 + 5n B
(51 B with 4 members, 04 s4.6). It describes the receiving client's own team.

## Invariants

- CS1: every decoder here is total: validate the whole message, then write; a rejected message writes nothing and never
  errors (100,000 mutations per id: `test_session_codec.gd`, `test_team_state_codec.gd`; `ClientSession.receive`: 100,000
  mutated server messages, `test_client_session.gd`). Accepted messages re-encode to the identical bytes.
- CS2: `receive` drops (counts) a message on the wrong channel, with an unknown, reserved or client-to-server id, above
  `Protocol.max_bytes`, or out of state; never parses it (04 s11.4).
- CS3: the client acknowledges only complete ticks (`BaselineStore.complete_tick`, R0 B.10 A-36), 10/s via SNAPSHOT_ACK.
- CS4: `ClientClock.clock` never jumps while synced (each `advance` moves it by elapsed x 0.95 .. 1.05); it jumps only on
  the first sample after `reset` (WELCOME / reconnect) or a > 500 ms discontinuity. Under TARGET it converges within 2 s.
  One snapshot sample per poll (the newest tick); a PONG polled after a stall of our own (> RESYNC_MS) is not a sample (NET-19).
- CS5: `NetPose`: between frames lerp / slerp; past the newest frame dead reckoning (gravity term per
  `BaselineFrame.base_grav`) for at most 3 ticks, then frozen with `stale`; a known blip shows its stored bucket
  (`shown_levels`' rule: no gravity even when DYING) and is never interpolated or extrapolated (A-103); at integer ticks the
  float dr(t) equals `Codec.dequantize_pos(shown_levels)` within one quantum. No allocation per entity.
  A projectile-block index shows no frame older than its roster generation's first FULL (`SnapshotDecoder.born`), and
  nothing between its ENTITY_META and that FULL: a recycled slot's previous occupant is never shown (NET-58).
- CS8: two sets (A-117). `NetUnknown.NEVER` = not replicated (overlay, cargo, cargo_kind, path_grid_version, team_owed,
  wreck_life_s); `PENDING` = rows whose decoder has not landed (landing_grade_last, the uncarried flags bits).
  `field_unknown(id, accessor)` is the per-field query: true for both sets, for TEAM_DETAIL accessors of another team or
  before the first TEAM_DETAIL, pilot-block fields off the own possessed unit, C-tier basis / vel, other teams' ai_tag, a
  wreck's radius (def radius, A-114), a def-gated byte not held (barrel_elevation, shield01) and an unresolved `link` end
  (tow, Extractor, a ship docked before it entered the roster); such an accessor returns the SimView default.
  `unknown(id)` = OR over the carried accessors only (`CARRIED`), received or not: false for the own possessed unit and an
  own-team tier-A ship, true for a C blip and another team's entity. Late / reordered snapshots and reliable KEYFRAMEs
  never feed the clock.
- CS6: `NetSimView` passes TEST-02 (`factories/net_sim_view_factory.gd`); its `exempt()` names exactly the failing clauses,
  each with a 04 s5.6 / s3.7 reason or an Open item (`test_factory_exempts_exactly_the_failing_clauses`).
- CS9 (R0 A-192): `NetSimView.set_team_state` applies a TEAM_STATE only when its tick is not older than the one held: an
  older one after a newer one is ignored, a duplicate changes nothing. A duplicate SNAPSHOT is STALE before its records are
  read, so it is never held and causes no ROSTER_GAP request (`test/net/test_channel2_rules.gd`).
- CS10 (NET-26): with WELCOME.slot 255 a SNAPSHOT is also accepted on CH_EVENTS (the delayed, reliable stream).
- CS11 (NET-67): a batch shot shows once, from its spawn tick to its lifetime, a HIT, its fuse or the ground (`test_remote_shots*.gd`).
- CS7: no Nodes, `await`, `Thread` or `WorkerThreadPool`; `tick()` is the only per-frame entry (web single-threaded).

## Performance budget

03 s10.2 "ClientSession.tick (decode + NetSimView + prediction) 1.0 ms PC / 3.0 ms mobile-web per 30 Hz tick" (R0 C1-23);
`NetSimView.sample` is O(1) (frame selection), poses are computed on first read per sample and the presentation read
(`read_poses`) belongs to 03 s10.2 "entity sync 2.4 ms". Rows are p95 (R0 B.22 A-115). Bandwidth: TEAM_STATE 51 B x 2/s (04 s4.6 row). Measured
(`test/net/test_client_session_perf.gd`, canonical 940 entities, dev box): see the PR perf note; PerfGate report-only.

## Test entry points

`test/unit/net/test_client_clock.gd`, `test/unit/net/test_team_state_codec.gd`, `test/unit/net/test_session_codec.gd`,
`test/unit/net/test_net_sim_view.gd` (with `known_blip_fixture.gd`, shared with `test_known_blip_presentation.gd`), `test/unit/net/test_net_tow_view.gd` and `test/net/test_tow_replication.gd` (NET-63),
`test/unit/sim/contract/factories/net_sim_view_factory.gd` (TEST-02), `test/net/test_client_session.gd`,
`test/net/test_client_session_perf.gd`, `test/unit/net/test_remote_shots.gd`, `test/net/test_remote_shots_link.gd` (NET-67); helpers `test/net/net_view_rig.gd`, `test/unit/net/net_fuzz.gd`.

## Open items

- CQ-1 closed by R0 B.22 A-112, landed in NET-58: projectile entities have a roster block (index 1,536 + slot - 4,096,
  capacity 3,584). `alive` / `pos` / `vel` / `basis` / `def_id` / `owner` / `team` / `radius` / `def_kind` / `read_poses` /
  `ids_in_cell` / `ids_near` / `projectiles_near` resolve them (`entry_of`); every other accessor answers a projectile id
  with its default, as `LocalSimView` does. TEST-02: `ids_in_cell` and `projectiles_near` pass; `alive`, `read_poses`,
  `radius`, `def_kind`, `wrecks` stay exempt for the wreck only (not in team 0's V, 04 s4.1); the rocket part of them is
  asserted in `test_net_sim_view_projectiles.gd`. `NetViewRig.lattice` keeps snapped entities in their GRID_HASH cell.
- CQ-6 closed by R0 B.25 A-133: on a live projectile id both views answer `def_id` (ProjectileDef id), `owner` / `team`
  (the shooter's), `radius` (def `radius_m`) and `def_kind` -1. `NetSimView` does (ENTITY_META, `test_net_sim_view_projectiles.gd`);
  **GD-45** aligns `LocalSimView` and adds the TEST-02 clause for both views.
- CQ-2 closed by A-111, landed in NET-39: `team_state` (own team from TEAM_STATE + TEAM_DETAIL players; others the
  default view with `unknown`), `player_state`, `order_head`, `pending_order`.
- CQ-3 (A-113) and CQ-4 (A-114) closed: `control_state` / `flip_cooldown01` pass TEST-02 at one wire quantum; a split
  wreck's radius is the def radius with `field_unknown(radius)`.
- CQ-5 closed by R0 B.23 A-116: `overlay`, `cargo`, `cargo_kind` are not replicated (`NetUnknown.NEVER`); `link`: the wreck's tow end
  is received since NET-63 (R0 B.34 A-165): `link(wreck)` = the towing ship from TETHERED / UNTETHERED pairs (events stamped with the packet
  tick, applied by `sample`), `flags()` reports F_TETHERED on both ends from the pairs and never from bit 6 on a ship (a ferrying
  Hauler is not TETHERED); a pair ends when either roster entry leaves (ROSTER_REMOVE: the events that would end it are roster scope and
  dropped), and re-entry falls back to bit 6; no join / KEYFRAME replay of pairs, so a reconnecting player's own towing ship reads
  TETHERED clear until a new event; a wreck with bit 6 and no pair reads TETHERED, link 0, `field_unknown(link)` true (a late joiner). The ship / pad
  ends come from DOCKED / LAUNCHED and own-team TEAM_DETAIL pads (NET-39, A-116).
- A-115: every 03 budget row is p95; `test_client_session_perf.gd` gates p95 through PerfGate (report-only off the pinned
  runner). Dev box: ClientSession.tick p50 0.49-0.60 ms, p95 1.09-1.30 ms (hosted CI 0.92 / 1.97 ms; tier-C ticks);
  no row re-priced. NET-18 adds prediction to the same row.
- `projectiles_near` returns the replicated entities only (A-112); batch shots are `read_shots` (NET-67), ended by a HIT
  only when its part is nonzero (part 0 = from no projectile: ramming, touchdown).
- `read_poses` over the canonical 940 entities costs 3.4 ms dev box / 5.1 ms CI, over the 03 s10.2 "entity sync 2.4 ms"
  row it is charged to; owner TA-52 (EntityViewPool.sync switch and re-measure, R0 B.11 A-56) with net support.
- NET-66 closed GD-41 / GD-38, `PROTOCOL_VERSION` 5. `shield01` = charge / cap of a dome def: the NET-61 def-gated tier-A byte
  (`NetDefs.held_def` = barrel or dome, byte = round(shield01 x 255), `FrameFiller`), gated by flags bit 6 "shield up" (clear = 0.0);
  within 1 / 255 of the sim, no longer exempt in the TEST-02 factory. A dome not in tier A (B / C, after a KEYFRAME) reads the last
  charge this view saw (1.0 when none) with `field_unknown` true, like `barrel_elevation`. `wreck_ore` = the wreck's hp byte x the from-def hp (the wreck's hp
  is its Ore, `hp01` = Ore / that hp clamped): within hp / 255, saturating at the from-def hp, 0.0 for non-wrecks; exempt in the
  factory only because the scene's wreck is not visible to team 0. `test/net/test_wreck_shield_parity.gd` pins both against
  `LocalSimView` (hook prompt included; partial-charge dome through ServerRig + FrameFiller).
- Other teams' `stockpile` / `unit_count` / `visible_enemy_ships` are not received by design (04 s3.7).
- `field_remaining` needs `detail.field_capacity` (Ore per field of the loaded map), set by the app; 0 until then. The
  server must likewise give `TeamDetailSender` capacities and a visibility predicate.
