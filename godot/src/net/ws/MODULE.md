# net/ws - MODULE.md

Contract for `WebSocketTransport` (NET-13; 04 s6.1-6.2, 01 ADR-07). `net/MODULE.md` is at its 300-line cap, so this transport has its own
file (as `net/events`, `net/keyframe`, `net/client`). The `.gd` file stays in `godot/src/net/`; this directory holds only this file. A change
to "Public API" or "Wire layout" is a contract change: contract tests first, same PR (ADR-11); `tools/gen_module_api.py --check` must pass; <= 300 lines.

| Field | Value |
|---|---|
| Responsibility | The WebSocket `Transport`: server bound to loopback (Caddy terminates `wss://`) or `*` for a LAN listen server, client `ws://` / `wss://`; channel-byte framing; keep-alive and RTT; 60 s (web) / 15 s (native) silence timeout; congestion flag. Single thread, driven from `poll()` (03 s11). |
| Lane owner tier | Sonnet |
| May depend on | `net` (`Transport`, `TransportStats`, `Protocol`) and Godot's `WebSocketMultiplayerPeer` / `WebSocketPeer` |
| Must never touch | `Thread`, `WorkerThreadPool`, `await`, Nodes, `sim` |
| Autoloads used | None |
| Status | implemented (NET-13). WebRTC is v1.1 (NET-34). |

## Public API

```gdscript
# owns: godot/src/net/transport_ws.gd
class_name WebSocketTransport extends Transport       # net/transport_ws.gd (04 s6.2); kind() == &"ws"
signal congestion_changed(conn: int, congested: bool)   # outbound backlog crossed 64 KB (on) or fell below 32 KB (off)
const CLIENT_CONN: int; const KEEPALIVE_CHANNEL: int; const KEEPALIVE_INTERVAL_MS: int; const TIMEOUT_WEB_MS: int; const TIMEOUT_NATIVE_MS: int   # 1, 0xFE, 10000, 60000, 15000
const CONGESTION_ON_BYTES: int; const CONGESTION_OFF_BYTES: int; const BUFFER_BYTES: int   # 65536, 32768, 262144
var conn_allocator: Callable                            # optional `func() -> int`: the ServerSession's session-wide counter (04 s6.1); unset = 1, 2, ...; a client's conn is CLIENT_CONN
const DEFAULT_BIND: String                              # "127.0.0.1"
var time_offset_ms: int                                 # test hook: virtual time added to the monotonic clock
func listen(port: int, bind_address: String = DEFAULT_BIND, tls: TLSOptions = null) -> Error   # server; "*" for LAN
func connect_to_url(url: String, tls: TLSOptions = null) -> Error   # client; connected(CLIENT_CONN) arrives from poll()
func shutdown() -> void                                 # drops everything, no events
func is_congested(conn: int) -> bool;  func connection_count() -> int
func set_platform_hint(conn: int, platform: int) -> void   # session calls it after HELLO; unknown server-side conns count as WEB (60 s)
func poll() -> void;  func send(conn: int, channel: int, bytes: PackedByteArray, _reliable: bool) -> void   # Transport overrides: frame = channel u8 + payload; reliable ignored
func close(conn: int, _reason: int) -> void;  func stats(conn: int) -> TransportStats;  func rtt_ms(conn: int) -> int   # rtt from keep-alive pong, 0 before the first
func kind() -> StringName;  func platform_hint(conn: int) -> int   # &"ws"; WEB for server-side conns until set_platform_hint
func feed_frame(conn: int, frame: PackedByteArray) -> void   # the one inbound decode path; total (fuzzed, 100,000 mutations)
```

## Wire layout

One WebSocket binary frame = one packet. Ordered and reliable (TCP); `reliable` is ignored; no unreliable-size limit applies, but the
snapshot channel keeps its 1,200 B cap upstream.

| Bytes | Meaning |
|---|---|
| `[ch u8][payload]` | `ch` 0-3 (`Protocol.CHANNEL_COUNT`); delivered through `packet(conn, ch, payload)`. Empty payload is legal. |
| `[0xFE][kind u8][stamp u32 LE]` | Transport-internal keep-alive: kind 0 ping, 1 pong (echoes the stamp; RTT = now - stamp, EWMA 3:1). Never delivered. |
| anything else | Unknown channel byte, empty frame, keep-alive of another length: dropped, counts nothing. |

## Invariants

- W1: any received frame (including keep-alive) resets the conn's silence timer; > 60 s (WEB) or > 15 s (native) of silence closes it with `DisconnectReason.TIMEOUT`.
- W2: a ping goes out every 10 s whatever the send traffic, so `rtt_ms` stays live on a busy link. A pong counts only if its stamp equals the outstanding ping's; anything else is ignored.
- W3: congestion has hysteresis (on above 64 KB or a refused `put_packet`, off below 32 KB); `congestion_changed` fires only on a flip.
- W4: conn ids come from `conn_allocator` (or the internal counter, 1, 2, ...), never from WebSocket peer ids; a client transport's only conn is `CLIENT_CONN` when no allocator is set. `close()` reports `LOCAL_CLOSE` from the next `poll()`, the peer sees `REMOTE_CLOSE`; a failed connect reports `ERROR`.
- W5: the server binds `DEFAULT_BIND` (loopback) unless told otherwise; TLS is never terminated here in production.
- W6: a refused `put_packet` on reliable channel 0 or 3 closes the conn with `ERROR` (reported from the next `poll()`) instead of leaving a hole in an ordered stream (`max_queued_packets` is set to `BUFFER_BYTES` so the byte limit is the only limit: Godot's count cap refuses silently); on channels 1 and 2 the frame is dropped and the conn flagged congested.

## Test entry points

`godot/test/net/test_ws_transport.gd` (NET-13): real loopback socket (ws on 127.0.0.1); framing both ways, large message, keep-alive RTT, 15 s / 60 s timeouts, traffic resets the timer, stalled receiver flips and clears the congestion flag, `conn_allocator` ids, 10 s ping on a busy link, forged / unsolicited pong ignored, refused reliable frame closes with ERROR, close in both directions, connect failure, two clients, fuzz of `feed_frame`.
