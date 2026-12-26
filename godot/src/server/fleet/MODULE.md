# server/fleet - MODULE.md

Contract for the match process's side of FleetManager (NET-30; 04 s9.3, s9.4, s13.1, s13.3; R0 A-207):
`godot/src/server/fleet/**` and `godot/src/server/fleet_agent_client.gd`. `server/MODULE.md` is near its 300-line cap,
so these classes have their own file; lane rules and dependencies are `server/MODULE.md`'s. A change to "Public API" or
"Invariants" is a contract change: contract tests first, same PR (ADR-11); `tools/gen_module_api.py --check` must pass.

| Field | Value |
|---|---|
| Responsibility | The allocation intake and ACK, building the allocated match, heartbeat, result / abort POST, the result spool, the replay file and its upload, the linger before exit. Not here: FleetManager (`server-ops/fleet-manager`), the FleetAgent (NET-29), the chat report sender (no in-match report exists yet). |
| Lane owner tier | Sonnet |
| May depend on | as `server` |
| Must never touch | as `server`; no Nodes (`main.gd` owns the loop), `await`, `Thread`; a token or key in a log or error string |
| Autoloads used | `Log`; `main.gd` loads `ContentDB` when the intake is opened |
| Status | implemented (NET-30) |

## Public API

```gdscript
# owns: godot/src/server/fleet_agent_client.gd
class_name FleetAgentClient extends RefCounted        # server/fleet_agent_client.gd
enum Outcome { NONE, PENDING, DELIVERED, SPOOLED, DROPPED }
const HEARTBEAT_MS: int; const SPOOL_WINDOW_MS: int; const RETRY_FIRST_MS: int; const RETRY_MAX_MS: int   # 5 s, 600 s, 1 s, 60 s
const REQUEST_TIMEOUT_MS: int; const UPLOAD_TIMEOUT_MS: int; const UPLOAD_ATTEMPTS: int                 # 5 s, 60 s, 3
const FLUSH_S: float; const SPECTATOR_EXTRA_S: float                                                    # 2.0, 2.0
var outcome: int; var drain_requested: bool; var opener: Callable; var replay: FleetReplay; var stats: MatchStats
func _init(env: FleetEnv, lifecycle: MatchLifecycle, content: ContentSet, seed_value: int = 0) -> void
func poll() -> void                                   # once per tick, after MatchLifecycle.tick()
func finished() -> bool                               # the process may exit 0
func linger_over() -> bool

class_name FleetEnv extends RefCounted                # server/fleet/fleet_env.gd
const ENV_URL: String; const ENV_TOKEN: String; const ENV_CONTROL_PORT: String; const ENV_SPOOL_DIR: String; const ENV_REPLAY_DIR: String
const ENV_UPLOAD_URL: String; const ENV_UPLOAD_TOKEN: String; const SPOOL_DIR_DEFAULT: String; const REPLAY_DIR_DEFAULT: String
var url: String; var token: String; var spool_dir: String; var replay_dir: String; var upload_url: String; var upload_token: String
var control_port: int; var error: String
func enabled() -> bool
static func parse(values: Dictionary) -> FleetEnv;  static func from_env() -> FleetEnv
static func url_ok(u: String) -> bool                 # https, or http on loopback

class_name FleetHttpCall extends RefCounted           # server/fleet/fleet_http_call.gd: one polled HTTPClient request
const MAX_RESPONSE: int
var done: bool; var status: int; var body: PackedByteArray      # status 0 = no response
static func start(method: int, url: String, headers: PackedStringArray, payload: PackedByteArray, timeout_ms: int) -> FleetHttpCall
func poll() -> void

class_name FleetPayloads extends RefCounted           # server/fleet/fleet_payloads.gd: request bodies, static
static func heartbeat(tick: int, phase: int, connected: PackedInt32Array, p95_tick_ms: float, bytes_out_per_s: int, entities: int) -> Dictionary
static func result(config: MatchConfig, reason: int, r: MatchResult, result_hash: PackedByteArray, players: Array[Dictionary], replay_object: String) -> Dictionary
static func abort(reason: int) -> Dictionary
static func report(reporter_user_id: String, reported_user_id: String, chat_msg_ids: PackedInt64Array, category: String, tick: int) -> Dictionary
static func u64_text(v: int) -> String

class_name MatchStats extends RefCounted              # server/fleet/match_stats.gd
var played: bool
func sample(session: ServerSession, config: MatchConfig) -> void
func player_rows(session: ServerSession, config: MatchConfig, r: MatchResult, reason: int) -> Array[Dictionary]

class_name FleetReplay extends RefCounted             # server/fleet/fleet_replay.gd
var object_key: String; var path: String
func start(session: ServerSession, content: ContentSet, config: MatchConfig, dir: String, unix_s: int, seed_value: int) -> void
func finish(session: ServerSession, result_hash: PackedByteArray, ended_tick: int) -> void

class_name AllocListener extends RefCounted           # server/fleet/alloc_listener.gd
const BIND: String; const PORT_BASE: int; const PATH: String; const HEALTH_PATH: String; const HEAD_MAX: int; const MAX_BYTES: int; const READ_MAX: int; const TIMEOUT_MS: int; const MAX_CONNECTIONS: int
var handler: Callable;  var token: String             # (body: Dictionary) -> int; the bearer /allocate must carry
func listen(port: int) -> Error;  func close() -> void;  func poll() -> void

class_name FleetMatchHost extends RefCounted          # server/fleet/fleet_match_host.gd
var lifecycle: MatchLifecycle; var client: FleetAgentClient; var listeners: Array[Transport]
func _init(env: FleetEnv, content: ContentSet, flags: ServerFlags) -> void
func allocate(body: Dictionary) -> int                # the ACK: 200, 409, 422, 500
func pending() -> bool;  func build() -> bool         # after the ACK has left: the world, session and client
```

## Process contract (the FleetAgent's side is `server-ops/RUNBOOK.md`, NET-29)

| Item | Value |
|---|---|
| Environment | `PW_FM_URL` (https base, without `/v1`) and `PW_PROCESS_TOKEN` together, or neither; `PW_CONTROL_PORT` (default 32000 + slot); `PW_JOIN_KEY_CURRENT` / `_PREVIOUS`; optional `PW_SPOOL_DIR`, `PW_REPLAY_DIR` (defaults under `/var/lib/planewar/`), `PW_REPLAY_UPLOAD_URL`, `PW_REPLAY_UPLOAD_TOKEN`. `PW_HOST` is not read |
| Control port | open from pre-warm to exit on 127.0.0.1; `POST /allocate` with `Authorization: Bearer <PW_PROCESS_TOKEN>`, body `{config, blocks}`, `Content-Length` required, at most 8 KB of headers and 64 KB of body; the status is the ACK; `GET /health` is 200 without a bearer, anything else 404. The world is built after the ACK (several seconds with no answer and no heartbeat) |
| Spool | R0 A-215: `<PW_SPOOL_DIR>/<match_id>.json` (the result body; written as `.json.tmp`, renamed) is there from the tick the match ends, deleted on a 2xx, left in place otherwise. The process and the FleetAgent may both take it, at any time: no lock, no owner; FleetManager keeps the first valid result per match id |
| Replay | `<PW_REPLAY_DIR>/<match_id>.pwr` once finished; while the match runs `ReplayWriter` writes `<match_id>.pwr.part` |
| Replay upload | `PUT <PW_REPLAY_UPLOAD_URL>/<replay_object>` (Bearer `PW_REPLAY_UPLOAD_TOKEN` if set), 2xx deletes the local file; after 3 failures the file stays. Without the URL the file stays and the result's `replay_object` is "" |
| Exit | 0 when the client is finished; 3 (`EXIT_NO_KEYS`) on a bad environment; 2 when the control port is taken or content fails to load; 1 when an acknowledged match cannot be built |

## Invariants

1. F1: heartbeats go every 5 s from the allocation until the outcome is delivered, spooled or given up.
2. F2 (A-215): a match that reached PLAYING writes its result to the spool in the tick it ends, before the first POST;
   any other ends with an abort POST, never spooled. Failures retry with doubling backoff (1 s to 60 s); 400 / 409 /
   413 are final. A 2xx deletes the file; a refusal and the end of the 600 s window leave it and the process exits.
   While the file cannot be written it is retried, and past the window the POSTs go on.
3. F3: FleetManager takes a result once per match id, so a lost response plus the replayed spool is one stored result.
4. F4 (A-207): the process stays 2 s after the end, and `spectator_delay_ticks` + 2 s of session ticks while a delayed
   spectator is connected. The replay upload comes after that.
5. F5: a plain `http` FleetManager or upload URL is accepted on loopback only; no token is logged.

## Test entry points

`godot/test/net/server/test_fleet_agent_client.gd` (outage, abort, linger, replay; on `fake_fleet.gd`),
`test_fleet_spool.gd` (A-215),
`test_fleet_parts.gd` (environment, HTTP, intake and its limits), `test_server_main_intake.gd` (the
`ServerMain` wiring), `test_fleet_payloads.gd` (bodies against the fixture).
