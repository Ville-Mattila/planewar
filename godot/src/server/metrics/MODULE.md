# server/metrics - MODULE.md

Contract for the match process's observability (NET-35; 04 s14): `godot/src/server/metrics/**`. `server/MODULE.md` is at
its 300-line cap, so these classes have their own file; lane rules and dependencies are `server/MODULE.md`'s. A change to
"Public API" or "Invariants" is a contract change: contract tests first, same PR (ADR-11);
`tools/gen_module_api.py --check` must pass. The FleetAgent's side, the dashboard and the alerts are `server-ops/`.

| Field | Value |
|---|---|
| Responsibility | The JSON log of the match process, the match counters, the metric set and its push to the FleetAgent, the end-of-match summary line. Not here: fleet metrics (`server-ops/fleet-manager`), client telemetry (NET-40). |
| Lane owner tier | Sonnet |
| May depend on | as `server` |
| Must never touch | as `server`; no Nodes, `await`, `Thread`; a name, account id, address, token or key in a line or a label |
| Autoloads used | `Log` (`ServerLog` is its sink) |
| Status | implemented (NET-35) |

## Public API

```gdscript
class_name ServerTelemetry extends RefCounted         # server/metrics/server_telemetry.gd: what ServerMain holds
const ENV_URL: String; const ENV_TOKEN: String; const PUSH_MS: int   # PW_METRICS_URL, PW_PROCESS_TOKEN, 5000
var server_log: ServerLog; var metrics: MatchMetrics; var pusher: MetricsPusher; var replay_object: String
func _init(url: String = "", token: String = "") -> void   # "" = no push
static func from_env() -> ServerTelemetry
func open() -> void                                   # installs the JSON log
func poll(session: ServerSession, lifecycle: MatchLifecycle, now_ms: int) -> void   # once per tick, after the session
func body(samples: Array[Array]) -> PackedByteArray   # {"match_id", "samples": [[name, labels, value]]}

class_name ServerLog extends RefCounted               # server/metrics/server_log.gd
const LEVELS: PackedStringArray; const REDACTED: String; const PATTERNS: PackedStringArray
static var current: ServerLog
var match_id: String; var session: ServerSession; var out: Callable
func install() -> void;  func uninstall() -> void
func sink(level: int, tag: StringName, msg: String) -> void
func write(level: int, tag: StringName, event_name: StringName, fields: Dictionary, msg: String = "") -> void
static func event(level: int, event_name: StringName, fields: Dictionary) -> void   # through Log when none is installed
static func scrub(text: String) -> String

class_name SessionStats extends RefCounted            # server/metrics/session_stats.gd: ServerSession.stats
const SLOTS: int; const TIERS: PackedStringArray; const REASONS: PackedStringArray   # 8; a b c; join stale_ack request team_out
var commands: Dictionary[int, int]; var tier_bytes: PackedInt64Array; var keyframes: PackedInt64Array; var strikes_total: int
var bytes_out: PackedInt64Array; var bytes_in: PackedInt64Array; var governor_ticks: PackedInt64Array
var keyframe_resets: PackedInt64Array; var strikes: PackedInt64Array; var reconnects: PackedInt64Array   # per slot
func command(kind: int, code: int) -> void
func snapshot_begin() -> void;  func snapshot_end() -> void
func retire(p: ServerPeer) -> void
func with_live(peers: Array[ServerPeer]) -> SessionStats

class_name MatchMetrics extends RefCounted            # server/metrics/match_metrics.gd
const QUANTILES: PackedFloat64Array; const QUANTILE_NAMES: PackedStringArray
func step(session: ServerSession, now_ms: int) -> Array[Array]   # one slice; the whole set every PHASE_COUNT + 2 calls

class_name MetricsPusher extends RefCounted           # server/metrics/metrics_pusher.gd
const TIMEOUT_MS: int; const WARN_MS: int; const LOCAL_HOST: String
var sent: int; var failed: int; var error: String
func _init(url: String, token: String) -> void
func busy() -> bool;  func push(body: PackedByteArray, now_ms: int) -> void;  func poll(now_ms: int) -> void

class_name MatchSummary extends RefCounted            # server/metrics/match_summary.gd
static func fields(session: ServerSession, outcome: int, reason: int, replay_object: String) -> Dictionary
```

## Log lines

One JSON object per line: `{t, level, match_id, tick, tag, event, msg?}` plus the event's fields (`conn`, `slot`, ...).

| event | level | fields |
|---|---|---|
| `log` | the call's | every `Log` line; text in `msg` |
| `match_started` | INFO | clients |
| `peer_joined` / `peer_left` | INFO (WARN when kicked) | conn, slot; reason, strikes |
| `governor` | WARN | conn, slot, from, level, bytes_per_s |
| `keyframe_reset` | WARN | conn, slot, scope |
| `match_summary` | INFO | outcome, reason, ticks, tick_ms{phase{p50,p95,p99}}, players[{slot, bytes_out, bytes_in, governor_s, keyframe_resets, strikes, reconnects}], governor_s, keyframe_resets, strikes, reconnects, replay |

## Metric set

`MatchMetrics` pushes `pw_tick_ms{phase, quantile}` (every `TickBudget` phase and `total`, over its 30 s window),
`pw_entities`, `pw_projectiles`, `pw_clients` (playing player links, spectators left out), per playing player link `pw_bytes_out_per_s` / `pw_bytes_in_per_s` /
`pw_rtt_ms` / `pw_loss_pct` / `pw_governor_level{slot}`, and the match totals `pw_snapshot_bytes{tier}`,
`pw_keyframes_total{reason}`, `pw_commands_total{kind, result}` (client commands; a bot's go through the sim),
`pw_strikes_total`, `pw_replay_bytes`. The FleetAgent takes nothing else (`server-ops/fleet-manager/src/agent/metrics.ts`):
a new metric or label is added there and to the fixture in the same PR.

## What the counts mean

- `pw_keyframes_total{reason="team_out"}`: the KEYFRAME that opens a defeated team's player's view to every team
  (NET-70). It is not a `join`, logs no `keyframe_reset` and is in no slot's `keyframe_resets`.
- `reconnects`: counted by `ReconnectFlow.joined` when a seat is taken again (by secret, by a new join token, or a
  seat after its player QUIT), at LOADED.
- `bytes_out`: every payload byte sent to the slot's links, `ClientLink.bytes_out_direct` (WELCOME, COMMAND_RESULT)
  included; `bytes_in`: every payload byte received from them.
- `pw_loss_pct` is, for a real native client, ENet's resend rate for reliable packets (smoothed, updated every 10 s),
  not lost snapshots: 20 % real loss read 0.04-0.20 %. It is always 0 for WebSocket clients. Nothing may decide or
  alert on it; use RTT, stale-ack keyframes and the governor level. (`LocalTransport`, in tests, reports the tick's
  unreliable drop share.)
- A push that fails is logged (WARN, status only) at most once per `WARN_MS`.

## Invariants

1. O1: observing never changes the match: no call from here writes to the sim, a link or a queue.
2. O2: no push blocks a tick (non-blocking `HTTPClient`, one request at a time); the set is built one `TickBudget` phase
   per tick, so no tick sorts more than one window.
3. O3: no name, account id, address, token or key in a line or a label: players are player slots; text is scrubbed.
4. O4: one `match_summary` per match, for ENDED and ABORTED alike.
5. O5: a push URL names a loopback or private address, so the process token stays on the host.

## Test entry points

`godot/test/net/server/test_server_metrics.gd` (shapes, log, push),
`test_server_metrics_values.gd` (every count against an independent one); soak `godot/test/soak/metrics_soak.tscn` (with
the FleetAgent's `soak_metrics` script (server-ops RUNBOOK) for a real agent behind it).

## Open items

- `replay_object` is "" until whoever records the replay sets `ServerTelemetry.replay_object` (NET-30's match host).
