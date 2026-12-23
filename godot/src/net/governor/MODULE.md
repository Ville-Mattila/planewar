# net/governor - MODULE.md

Contract for `godot/src/net/governor/**`: the per-client bandwidth governor and its `TransportStats` accounting
(NET-09; 04 s4.2, s14). `net/MODULE.md` is at its 300-line cap, so this subsystem has its own file (R0 B.9 A-21
precedent). A change to "Public API" or "Invariants" is a contract change: contract tests first, same PR (ADR-11);
`tools/gen_module_api.py --check` must pass; <= 300 lines (ADR-14).

| Field | Value |
|---|---|
| Responsibility | Server: per client, turn the bytes it was sent into a 1 s rate and a level, and set the level's knobs on the client's `InterestClient` and `EventAudience`. Not here: sending, logging and metric export (the server lane reads the counters), the interest tiering itself (`net/interest`). |
| Lane owner tier | Sonnet |
| May depend on | `net` (`InterestClient`, `EventAudience`, `Transport`, `TransportStats`, `WebSocketTransport`) |
| Must never touch | Nodes, `await`, `Thread`, `WorkerThreadPool` (web is single-threaded, 03 s11); `sim` |
| Autoloads used | None |
| Status | implemented (NET-09) |

## Public API

```gdscript
class_name RateGovernor extends RefCounted             # one per connected client; net/governor/rate_governor.gd
enum Level { NORMAL, REDUCED, CRITICAL }               # append-only; REDUCED: B 10 Hz, C 1 Hz; CRITICAL: also A cap 24, no shot re-send
const TICK_HZ: int; const WINDOW_TICKS: int; const DROP_SPAN_TICKS: int; const RECOVER_SPAN_TICKS: int   # 30; 30; 60 (2 s); 150 (5 s)
const REDUCE_BPS: int; const CRITICAL_BPS: int; const RECOVER_BPS: int; const RTT_GROWTH_MS: int         # 32000; 40000; 24000; 400
const B_PERIOD_REDUCED: int; const C_PERIOD_REDUCED: int; const A_CAP_CRITICAL: int                      # 3; 30; 24
var level: int                                         # Level now
var peak_level: int; var drops: int; var reduced_ticks: int; var critical_ticks: int                     # per-match metrics (04 s14); drops = level rises
var bytes_total: int; var packets_total: int; var loss_estimate: float                                   # from observe()
func observe(transport: Transport, conn: int) -> int   # once per server tick: drains stats(conn), reads WebSocket RTT / congestion, returns account()
func account(bytes_out: int) -> int                    # once per server tick with that tick's bytes; returns the level
func link_state(rtt_ms: int, congested: bool) -> void  # WebSocket links only; rtt_ms 0 = no sample
func rate_bps() -> int                                 # bytes of the last WINDOW_TICKS account() calls
func apply(client: InterestClient, audience: EventAudience = null) -> void   # sets a_cap, b_period, c_period and resend_shots
func reset() -> void                                   # level, window, RTT baseline and counters
```

## Rules (04 s4.2 as built)

- Rate = payload bytes of the last 30 ticks (`TransportStats.bytes_out`, every channel; no IP / ENet / TLS overhead; 1 KB = 1,000 B).
- Drop: every 1 s window of a 2 s span is over the threshold (31 consecutive over windows). Above 32,000 B/s:
  REDUCED; above 40,000 B/s: CRITICAL. A steady overload trips at most 2 s after it starts.
- Recover: the 1 s rate has read under 24,000 B/s for 5 s (150 consecutive under windows), straight to NORMAL.
  Unlike the drop (an upper bound, so its span includes the window fill), this is a lower bound. Between 24,000 and 32,000 B/s the level holds.
- WebSocket: RTT more than 400 ms above the lowest sample, or `WebSocketTransport.is_congested`, raises to at
  least REDUCED at once and blocks recovery while it lasts. `rtt_ms` is a 1/4-weight average sampled every 10 s, so
  the RTT rule reacts slowly; `is_congested` is what acts at once.

## Wiring (server lane)

One `RateGovernor` per `ServerPeer`.
- `governor.apply(p.interest, p.audience)` goes before the join gate at the top of `ServerFeed._assign`, not just before
  `interest.assign`: the gate reads `cl.c_period`, and a period changed between the gate and `assign` can put the join
  KEYFRAME on a non-C tick (server S4).
- `governor.observe(p.link.transport, p.link.conn)` runs once per `ServerSession.tick()` after `_feed`, also on ticks
  where the world did not advance, and is the only `stats()` reader of that conn.
- The server logs level changes and exports `level` as `pw_governor_level` (04 s14).

## Invariants

- G1: a burst confined to one tick (the join / stale-ack KEYFRAME, 22.8 KB at 1,200 entities) never changes the level:
  it lies in at most 30 windows.
- G2: `level` rises at once from any lower level and falls only to NORMAL, after a full recovery span.
- G3: `account` is O(1) and allocation-free; the state is a pure function of the call sequence.
- G4: `observe` is the only reader of the link's `stats()` (the call drains the counters); others read `bytes_total`.

## Data owned

None: the numbers are the 04 s4.2 net constants, not sim balance.

## Test entry points

`godot/test/unit/net/test_rate_governor.gd` (thresholds, spans, G1-G3, knobs),
`godot/test/net/test_rate_governor_link.gd` (scripted overload over `LocalTransport` with real `Interest`: B at 10 Hz
within 2 s, back after 5 s under budget; `observe` totals).
