# server/spectator - MODULE.md

Contract for `godot/src/server/spectator/**` (NET-26; 04 s13.3, s11.1, s4.1; R0 A-194). `server/MODULE.md` is near its
300-line cap, so these classes have their own file. A change to "Public API" or "Invariants" is a contract change:
contract tests first, same PR (ADR-11); `tools/gen_module_api.py --check` must pass; <= 300 lines (ADR-14).

| Field | Value |
|---|---|
| Responsibility | The spectator role: admission (token role, `delayed` flag, cap), the join, camera hints, the 10 s delay buffer. Not here: the spectator overlay (06, UX-42), eliminated players as spectators of their own team (ADR-10). |
| Lane owner tier | Sonnet (Opus review) |
| May depend on | as `server` |
| Must never touch | as `server`; no Nodes, `await`, `Thread`; a token in a log or error string |
| Autoloads used | `Log` (a refused token by Outcome name; a full buffer) |
| Status | implemented (NET-26) |

## Public API

```gdscript
class_name Spectators extends RefCounted              # server/spectator/spectators.gd: `ServerSession.spectators`
const TEAM: int; const FOLLOW_BYTES: int                # 255 (WELCOME.team); 5
var max_count: int; var delay_ticks: int                # match_rules, then MatchConfig (`MatchLifecycle.allocate`)
var seated_users: Array[PackedByteArray]                # the allocation's players (`allocate`)
func delayed_tick() -> int                              # the world tick of `delay_ticks` session ticks ago
func _init(content: ContentSet) -> void
func admit(s: ServerSession, p: ServerPeer, h: HelloMsg, w: WelcomeInfo, now_ms: int) -> void   # WELCOME or REFUSE
func live(s: ServerSession, except: ServerPeer = null) -> int
func join(s: ServerSession, p: ServerPeer, tick: int) -> void   # LOADED
func gone(s: ServerSession, p: ServerPeer) -> void      # the peer is dropped
func advance(s: ServerSession) -> void                  # once per session tick, first
static func is_own_control(id: int) -> bool             # INTEREST_HINT, LEAVE, SPECTATE_FOLLOW
static func follow(p: ServerPeer, b: PackedByteArray) -> void
static func follow_slot(p: ServerPeer, it: Interest) -> int

class_name DelayedTransport extends Transport         # server/spectator/delayed_transport.gd: `ServerPeer.delayed`
const MAX_BYTES: int; const STREAM_BYTES_PER_TICK: int; const BURST_TICKS: int; const MAX_SKIP_TICKS: int   # 240000, 600, 4, 8
const IMMEDIATE: PackedByteArray                        # WELCOME, REFUSE, ADMIN_NOTICE, PONG
var inner: Transport; var delay_ticks: int; var tick: int; var buffered_bytes: int; var peak_bytes: int; var overflowed: bool
func _init(p_inner: Transport, p_delay_ticks: int) -> void
func send(conn: int, channel: int, bytes: PackedByteArray, reliable: bool) -> void
func snapshot_due() -> bool;  func held() -> int;  func advance() -> void
func close(conn: int, reason: int) -> void;  func stats(conn: int) -> TransportStats;  func rtt_ms(conn: int) -> int
func kind() -> StringName;  func platform_hint(conn: int) -> int
```

`ServerPeer` carries `spectating`, `delayed`, `nonce` and `follow_id`.

## Invariants

1. SP1: a SPECTATOR HELLO with `ServerSession.tokens` needs a token of role SPECTATOR and slot 255; a spectator token never
   seats a player and a player token never admits a spectator (TOKEN_INVALID). Over `max_count` live links: MATCH_FULL.
   A token whose user is allocated or seated in the match is TOKEN_INVALID; a kicked link's token is RATE_LIMIT while
   the link closes.
2. SP2: no seat, no `add_player`, no session id or reconnect secret (WELCOME carries zeros), slot 255, team 255.
3. SP3 (A-194): the token is pending until the link's LOADED; the same token replaces the link until then; LOADED,
   LEAVE(QUIT) and a kick burn it. A spectator that drops after LOADED needs a new token.
4. SP4: the delay applies unless a verified token lacks the `delayed` flag (a tokenless session always delays). It is
   counted in session ticks, so lobby, countdown and MATCH_END are delayed too. Everything sent to the link goes through
   `link.transport` and waits `delay_ticks`, except IMMEDIATE: WELCOME (the map must load; `tick` is the delayed one, and
   players[] is the roster as of now), REFUSE and ADMIN_NOTICE (the link closes before a delayed copy could leave), PONG
   (clock sync; `delayed_tick`, which runs on for `delay_ticks` after the world stops). A new message type is delayed by
   default.
5. SP5: commands answer REJECTED_NO_RIGHTS and never reach the sim; INPUT is dropped, SNAPSHOT_ACK too on a delayed link (read on an undelayed one); of the control
   messages only INTEREST_HINT, SPECTATE_FOLLOW and LEAVE are read. No POSSESS_ACK or RELEASED is ever sent to it.
6. SP6: the view is every present entity (roster over the full world, C cap lifted), tiers around the followed entity or
   the focus cell; every team's events (roster rules apply); TEAM_DETAIL with the players[] scores only; no TEAM_STATE (it
   names no team).
7. SP7: a delayed stream sends SNAPSHOT on CH_EVENTS and the server takes each queued one as acked (client acks arrive
   past the 32-frame ring): reliable and ordered, so every delta base is held by the client. A skipped snapshot tick
   leaves the baseline where it was.
8. SP8: `buffered_bytes` <= MAX_BYTES always; a link that would pass it is closed.

## Test entry points

`godot/test/net/server/test_spectators.gd` (delay, cap, roles, rights, buffer, canonical scene) on `spectator_rig.gd` and
`delayed_probe.gd`; `test_first_join.gd` (A-194 for seats).

## Open items

- needs UX-42: the overlay calls `ClientSession.spectate` and sends INTEREST_HINT.
