# server/spectator - MODULE.md

Contract for `godot/src/server/spectator/**` (NET-26; 04 s13.3, s11.1, s4.1; R0 A-194). `server/MODULE.md` is near its
300-line cap, so these classes have their own file. A change to "Public API" or "Invariants" is a contract change:
contract tests first, same PR (ADR-11); `tools/gen_module_api.py --check` must pass; <= 300 lines (ADR-14).

| Field | Value |
|---|---|
| Responsibility | The spectator role: admission (token role, `delayed` flag, cap), the join, camera hints, the 10 s delay buffer. Not here: the spectator overlay (06, UX-42), eliminated players watching in place (A-209, NET-70). |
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
var force_delay: bool;  var cap_bytes: int             # a pvp_* match (`allocate`); match_rules `spectator_buffer_kb` x 1000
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
const SHOTS_OFF_PERCENT: int; const SHOTS_ON_PERCENT: int; const MIN_STRIDE: int; const MAX_STRIDE: int      # 75, 50, 2, 3
const STRIDE_PERIOD: int; const PAUSE_FACTOR: int; const MAX_SKIP_TICKS: int   # InterestClient.C_PERIOD, 2, 8
const IMMEDIATE: PackedByteArray                        # WELCOME, REFUSE, ADMIN_NOTICE, PONG
var inner: Transport; var delay_ticks: int; var cap_bytes: int; var tick: int; var buffered_bytes: int; var peak_bytes: int
var stride: int; var paused: bool; var shots_off: bool; var released_bytes: int
func _init(p_inner: Transport, p_delay_ticks: int, p_cap_bytes: int) -> void
func send(conn: int, channel: int, bytes: PackedByteArray, reliable: bool) -> void
func snapshot_due() -> bool;  func take_resume() -> bool;  func held() -> int;  func advance() -> void
func ack(acked_tick: int) -> void;  func unacked_bytes() -> int
func close(conn: int, reason: int) -> void;  func stats(conn: int) -> TransportStats;  func rtt_ms(conn: int) -> int
func kind() -> StringName;  func platform_hint(conn: int) -> int
```

`ServerPeer` carries `spectating`, `delayed`, `nonce`, `follow_id`, the late-tier flags and `wire()` (what the rate
governor observes: the transport under the buffer).

## Invariants

1. SP1: a SPECTATOR HELLO with `ServerSession.tokens` needs a token of role SPECTATOR and slot 255; a spectator token never
   seats a player and a player token never admits a spectator (TOKEN_INVALID). Over `max_count` live links: MATCH_FULL.
   A token of a `MatchConfig` player, joined or not, is SEATED_USER (wire TOKEN_INVALID) until the match ends, also after that user quit.
2. SP2: no seat, no `add_player`, no session id or reconnect secret (WELCOME carries zeros), slot 255, team 255.
3. SP3 (A-194, A-205): the token is pending until the link's LOADED; the same token replaces the link until then; LOADED,
   LEAVE(QUIT) and a kick burn it, at the moment it happens. A spectator that drops after LOADED needs a new token.
4. SP4: a pvp_* match delays every spectator; elsewhere the delay applies unless a verified token lacks the `delayed` flag
   (tokenless sessions delay). It is counted in session ticks, so lobby, countdown and MATCH_END are delayed too.
   Everything sent to the link goes through `link.transport` and waits `delay_ticks`, except IMMEDIATE: WELCOME (the map
   must load; `tick` is `delayed_tick`, players[] is the roster as of now), REFUSE and ADMIN_NOTICE (the link closes before
   a delayed copy could leave), PONG (clock sync; `delayed_tick`). A new message type is delayed by default.
5. SP5 (A-207): `delayed_tick` is the world tick as it was `delay_ticks` session ticks ago, 0 before that; it runs on
   after the world stops.
6. SP6: commands answer REJECTED_NO_RIGHTS and never reach the sim; INPUT is dropped; of the control messages only
   INTEREST_HINT, SPECTATE_FOLLOW and LEAVE are read. No POSSESS_ACK or RELEASED is ever sent to it. SNAPSHOT_ACK is read:
   a delta base on an undelayed link, only the backlog count on a delayed one.
7. SP7: the view is every present entity (roster over the full world, C cap lifted), tiers around the followed entity or
   the focus cell; every team's events (roster rules apply); TEAM_DETAIL with the players[] scores only; no TEAM_STATE.
   PROJECTILE_BATCH only for shooters in tier A or B (none with no hint and nothing followed).
8. SP8: a delayed stream sends SNAPSHOT on CH_EVENTS, without duplicate shots, and the server takes each queued one as
   acked (client acks are 300 ticks old): reliable and ordered, so every delta base is held by the client.
9. SP9 (A-202): `cap_bytes` paces and never closes. Over 75 % no shots until under 50 %; over the cap snapshots on an even
   stride clamp(ceil(bytes / cap), 2, 3), changed every 15 ticks only, a skipped tier B / C sent on the next one; over 2 x
   the cap no snapshots and no stale-keyframe rule, then a KEYFRAME(ALL). Reliable messages are never dropped.
10. SP10 (A-203): a link, on any transport, with more than `cap_bytes` released since its last acknowledged
    snapshot is closed (Godot exposes no unsent ENet backlog).

## Test entry points

`godot/test/net/server/test_spectators.gd` (delay, cap, roles, rights), `test_delayed_transport.gd` (pacing) and
`godot/test/net/test_spectator_load.gd` (the 04 s4.5 load on `spectator_load.gd`), on `spectator_rig.gd` and `delayed_probe.gd`; `test_first_join.gd` (A-194 for seats).

## Open items

- needs UX-42: the overlay calls `ClientSession.spectate` and sends INTEREST_HINT.
