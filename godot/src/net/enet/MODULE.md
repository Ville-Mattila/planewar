# net/enet - MODULE.md

Contract for `ENetTransport` (NET-12; 04 s2.1, s6.1, s6.2, s6.3, s11.2). `net/MODULE.md` is at its 300-line cap, so this
transport has its own file (as `net/keyframe`); the file itself stays at `godot/src/net/transport_enet.gd` (04 s6.2) and is
claimed here with `# owns:`. A change to "Public API" or "Invariants" is a contract change: contract tests first, same PR
(ADR-11); `tools/gen_module_api.py --check` must pass; <= 300 lines (ADR-14).

| Field | Value |
|---|---|
| Responsibility | The native UDP transport: an `ENetConnection` host (server: `create_host_bound`, client: `create_host` + `connect_to_host`) driven from `poll()`, four ENet channels mapped to the four protocol channels, conn ids from the session counter, ENet timeouts, disconnect reasons. Not here: WebSocket (NET-13), the handshake (`ClientSession`, NET-17), `ServerSession` (NET-15), DTLS (NET-33, v1.x). |
| Lane owner tier | Sonnet |
| May depend on | `net` (`Transport`, `TransportStats`, `Protocol`); Godot `ENetConnection` / `ENetPacketPeer` (RefCounted, no Nodes) |
| Must never touch | Nodes, `await`, `Thread`, `WorkerThreadPool`, `SceneMultiplayer` / `ENetMultiplayerPeer` (their system channels shift the channel numbers and they hide the disconnect data word); `sim` |
| Autoloads used | None |
| Status | implemented (NET-12) |

## Public API

```gdscript
# owns: godot/src/net/transport_enet.gd
class_name ENetTransport extends Transport            # net/transport_enet.gd; kind() == &"enet"
const MAX_CLIENTS: int = 16
const TIMEOUT_LIMIT_MS: int = 1000                    # ENetPacketPeer.set_timeout(limit, minimum, maximum), 04 s6.2
const TIMEOUT_MIN_MS: int = 5000
const TIMEOUT_MAX_MS: int = 15000
const MAX_EVENTS_PER_POLL: int = 2048
const DISCONNECT_DATA_BASE: int = 1                   # ENet disconnect data = BASE + reason; 0 = the peer never said goodbye
const PACKET_LOSS_SCALE: float = 65536.0
var conn_allocator: Callable                          # optional `func() -> int`: the ServerSession's session-wide counter; unset = 1, 2, ...
var timeout_limit_ms: int;  var timeout_min_ms: int;  var timeout_max_ms: int   # set before listen() / connect_to()
static func flags_for_channel(channel: int) -> int    # ENetPacketPeer.FLAG_RELIABLE (0, 3), FLAG_UNSEQUENCED (1, 2; R0 A-192); -1 out of range
static func new_server() -> ENetTransport
static func new_client() -> ENetTransport
func listen(port: int, max_clients: int = MAX_CLIENTS, bind_address: String = "*") -> Error   # port 0 = ephemeral
func connect_to(host: String, port: int) -> Error     # async: connected / disconnected(ERROR) fire from poll()
func is_open() -> bool;  func bound_port() -> int;  func connection_count() -> int;  func is_connected_to(conn: int) -> bool
func shutdown() -> void                               # flush a disconnect to every peer, release the socket; no signals
func kind() -> StringName                             # &"enet"
func rtt_ms(conn: int) -> int                         # ENet PEER_ROUND_TRIP_TIME; 0 for unknown / unestablished
func send(conn: int, channel: int, bytes: PackedByteArray, _reliable: bool) -> void
func close(conn: int, reason: int) -> void
func stats(conn: int) -> TransportStats               # counts since the previous call; loss_estimate from PEER_PACKET_LOSS
func poll() -> void
```

`platform_hint` is inherited (a native value; the real platform comes from HELLO).

## Invariants

- Protocol channel n is ENet channel n, 4 channels on both ends, `COMPRESS_NONE`. Packet flags come from `flags_for_channel`
  (= `Protocol.CHANNEL_MODE`); the `reliable` argument of `send` is advisory and ignored. Channel 2 is unsequenced (R0 A-192): ENet
  delivers its packets in any order, the receivers keep the newest; ENet's own duplicate window is not relied on.
- `send` flushes the host at once (`ENetConnection.flush()`): a packet leaves in the tick it was sent, not at the next `poll()`.
- Signals fire only from `poll()`, in ENet service order; at most `MAX_EVENTS_PER_POLL` events per poll.
- Conn ids come from `conn_allocator` (or the internal counter), never from ENet peer ids. A client transport's only conn is the first id.
- Disconnect reasons: `LOCAL_CLOSE` (`close()`; emitted on the next `poll()`, `send` is dead at once), `REMOTE_CLOSE` (peer's ENet disconnect
  carried data >= 1), `TIMEOUT` (disconnect event with data 0: ENet gave up), `ERROR` (a connect attempt that never completed). Exactly one
  `disconnected` per conn; none for `shutdown()`.
- `close(conn, reason)` uses `peer_disconnect_later` with `DISCONNECT_DATA_BASE + reason` as the data word: reliable packets queued before it are delivered first. Packets for a closing or unestablished peer are dropped.
- Timeouts are applied when the connection is created (client) and again on connect (both ends): `set_timeout(limit, min, max)`.
- Unreliable payloads over the ENet MTU are promoted to reliable fragments by ENet (R2 s5.4); the 1,200 B cap is the snapshot builder's job.
- `send` to an unknown conn, a closed conn or a channel outside 0-3 is a silent no-op. No decoding happens here: bytes pass through untouched.

## Performance budget

`poll()` is one `service(0)` loop; per packet one `get_packet()` and one signal. No per-packet allocation beyond the packet bytes.

## Test entry points

`godot/test/net/test_transport_enet.gd` (NET-12, real UDP on 127.0.0.1 with ephemeral ports, both ends polled in one process): channel
flag mapping, two clients with distinct conn ids, session-wide allocator, every channel delivers on its own number both ways, reliable order
and fragmented packets intact, unreliable delivery, REMOTE_CLOSE / LOCAL_CLOSE both ways, TIMEOUT of a silent peer, ERROR on a failed
connect, stats and RTT, invalid sends ignored.

## How to add X

A fifth channel: append to `Protocol.CHANNEL_MODE` / `CHANNEL_COUNT` (contract change), nothing changes here. Encryption: NET-33.
