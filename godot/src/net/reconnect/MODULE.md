# net/reconnect - MODULE.md

Contract for `godot/src/net/reconnect/**`: the client's reconnect loop (NET-20; 04 s5.7, 01 ADR-07). The server half is
`server/reconnect/MODULE.md`. A change to "Public API" or "Invariants" is a contract change: contract tests first, same
PR (ADR-11); `tools/gen_module_api.py --check` must pass; <= 300 lines (ADR-14).

| Field | Value |
|---|---|
| Responsibility | Retry a lost match connection: connector rotation (transport fallback), pacing, the 120 s window. |
| Lane owner tier | Sonnet |
| May depend on | as `net` |
| Must never touch | Nodes, `await`, `Thread`, `server/`, `platform/` (the app supplies the connectors and persists the credentials) |
| Autoloads used | None |

## Public API

```gdscript
class_name ClientReconnect extends RefCounted         # net/reconnect/client_reconnect.gd; `ClientSession.reconnect`
const RETRY_MS: float; const HELLO_WAIT_MS: float; const WINDOW_MS: float   # 2000, 5000, 120000
var connectors: Array[Callable]; var attempts: int; var used: int; var lost_ms: float
func step(s: ClientSession) -> void                    # called by ClientSession.tick
func note_connected(now_ms: float) -> void            # the attached transport connected and HELLO left
func can_retry() -> bool                              # a HELLO has left and `connectors` is not empty
```

## Invariants

- R1: an attempt every `RETRY_MS`; one that connected gets `HELLO_WAIT_MS` for its WELCOME.
- R2: connectors are used in turn, the first one first; `used > 0` means the fallback carried the reconnect.
- R3: the window is measured from the first loss and restarts only after PLAYING; past it the session is ENDED.
- R4: a reconnect's WELCOME resets roster, baselines, keyframe sequence and view before the join is decoded; a LOADED
  map is re-announced at once. Prediction is SUSPENDED from the loss until POSSESS_ACK, or NONE once PLAYING without one.

- R5 (R0 A-194): a link lost before the first WELCOME is retried too when `can_retry`, with the same token and the newest
  credentials; without connectors, or if no HELLO ever left, the session is ENDED.

## Test entry points

`godot/test/net/server/test_reconnect.gd` (reconnect_test) and `test_first_join.gd` on `reconnect_rig.gd`.

## How to add X

A new transport in the fallback order: add its connector to `connectors` (app lane); nothing here changes.
