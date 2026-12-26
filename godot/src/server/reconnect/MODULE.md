# server/reconnect - MODULE.md

Contract for `godot/src/server/reconnect/**` (NET-20; 04 s5.5, s5.7, s11.4; 05 s9; R0 B.19 A-101). `server/MODULE.md` is
near its 300-line cap, so these classes have their own file. The client half is `net/reconnect/MODULE.md`. A change to
"Public API" or "Invariants" is a contract change: contract tests first, same PR (ADR-11);
`tools/gen_module_api.py --check` must pass; <= 300 lines (ADR-14).

| Field | Value |
|---|---|
| Responsibility | Session ids and single-use reconnect secrets, the grace timer, the kick ban, taking a seat from a link that is still up, PLAYER_STATUS, the bot takeover hook; and the per-peer TEAM_DETAIL feed (NET-39 wiring). Not here: the sim's disconnect (HandoffFlow.leave, 05 C12), the caretaker itself (sim_ai, 05 s9), the rate governor (`net/governor`, wired in ServerFeed / ServerSession). |
| Lane owner tier | Sonnet |
| May depend on | as `server` |
| Must never touch | as `server`; no Nodes, `await`, `Thread`; a secret in a log or error string |
| Autoloads used | None |
| Status | implemented (NET-20) |

## Public API

```gdscript
class_name ReconnectFlow extends RefCounted           # server/reconnect/reconnect_flow.gd: `ServerSession.reconnect`
const NO_SLOT: int; const NO_STATUS: int; const NO_HOOK: int; const ECONOMY_PROFILE: int   # -1, -1, -2, 2
const PROFILE_IDS: Array[StringName]; const CARETAKER_ID: StringName
var on_takeover: Callable                              # (slot: int, at_once: bool); default: the caretaker when at_once
var grace_ticks: int; var status: PackedInt32Array; var grace_until: PackedInt32Array; var statuses_sent: int
func _init(content: ContentSet, ai: AiDriver) -> void
func slot_of(h: HelloMsg) -> int                       # the seat a session id + secret prove, else NO_SLOT
func issue(slot: int, proven: PackedByteArray) -> int  # new pending secret, returns the session id; empty `proven` = start over
func secret_of(slot: int) -> PackedByteArray           # the pending one
func held(slot: int) -> bool                          # in grace and the player has sent LOADED once (claim_seat skips it)
func banned(s: ServerSession, slot: int, now_ms: int) -> bool
func seize(s: ServerSession, p: ServerPeer, slot: int) -> int   # seat index; closes a live holder as `replaced`
func joined(s: ServerSession, p: ServerPeer) -> void   # LOADED
func gone(s: ServerSession, p: ServerPeer, now_ms: int) -> void   # once, when the peer is dropped
func update(s: ServerSession, t: int) -> void          # per tick: grace expiry, PLAYER_STATUS
func message(view: SimView, slot: int, t: int, team_out: bool = false) -> PackedByteArray

class_name TeamDetailFeed extends RefCounted          # server/reconnect/team_detail_feed.gd: `ServerFeed.detail`
const PERIOD_TICKS: int                                # 15 (2 Hz)
var messages: int; var bytes: int; var gathers: int
func _init(defs: NetDefs) -> void
static func due(team: int, t: int) -> bool
func send(p: ServerPeer, world: SimWorld, t: int, slots: PackedInt32Array, full: bool) -> void
```

`ServerPeer` carries `governor: RateGovernor`, `detail: TeamDetailSender` and the flags `replaced`, `reconnecting`,
`quit`, `status_told`.

## Invariants

1. RC1: a secret is 16 random bytes, rotated in every WELCOME and single-use per reconnect. At most two are valid, both
   bound to that seat: the last confirmed one and the pending one of the latest WELCOME; LOADED (or a HELLO carrying the
   pending one) confirms it and drops the other. A WELCOME lost with its link, any number of times, therefore leaves the
   client's secret valid. Any other secret is REFUSE(TOKEN_INVALID) (with `ServerSession.tokens`, a HELLO may still
   present a fresh join token). A valid secret needs no token.
2. RC2: a valid secret, or with `tokens` a valid token of the bound user, takes the seat of a link that is still up
   (no MATCH_FULL): that link closes as `replaced`, no `remove_player`, so the possession and its epoch stay and
   POSSESS_ACK follows the join KEYFRAME. Without either, a full match stays MATCH_FULL.
3. RC3: a lost link is DISCONNECTED_GRACE until `disconnect_tick + reconnect_grace_s`, then BOT_TAKEOVER; the player may
   still return (RECONNECTED). LEAVE(QUIT) is LEFT at once, forfeits the secret and calls `on_takeover(slot, true)`;
   LEAVE(TO_MENU) and CRASH_REPORTED keep the grace (04 NQ5).
4. RC4: a kicked link's seat refuses its secret and its user's tokens with RATE_LIMIT for `kick_ban_ms` from the kick,
   also while the kicked link is still closing.
   `grace_ticks` is `match_rules.reconnect_grace_s` until `MatchLifecycle.allocate` sets the MatchConfig's (M8).
5. RC5: PLAYER_STATUS (channel 0) goes to every joined peer on change, and the whole table of human seats to a peer
   after its join KEYFRAME. flags: AUTO_ECONOMY = `adjutant_profile` economy; ADJUTANT_ON = a profile set, or the slot is
   a bot's (BOT_TAKEOVER, LEFT); TEAM_OUT = the slot's team is in `ServerSession.team_out` (NET-70), and such a slot is
   told even when no human was seated in it, as ELIMINATED_COMMANDER. Flags and elimination are polled one slot per tick
   and sent when the status byte or the flags change.
6. RC6: channel-3 order of a reconnect: ENTITY_META, KEYFRAME(ALL), TEAM_DETAIL(FULL); TEAM_STATE is sent before
   MATCH_STATE(PLAYING) (R0 B.19 A-101).
7. TF1: TEAM_DETAIL is FULL after every KEYFRAME(ALL), else changed rows at 2 Hz on the team's tick; rows are gathered
   once per team and tick. A field's row is sent only while a sensor of the team sees the field.

## Test entry points

`godot/test/net/server/test_reconnect.gd` (reconnect_test) on `reconnect_rig.gd`;
`godot/test/net/server/test_server_feed_net20.gd` (TEAM_DETAIL, governor, tier-C refresh re-check, status flags).

## Open items

- The default `on_takeover` calls `AiDriver.set_adjutant(slot, adjutant_caretaker)` when the driver has an Adjutant
  runner (AI-29); the returning player gets the profile the slot ran before.
- A WELCOME lost on the first join leaves no secret and a burnt token nonce (NET-27, with the Architect). The Adjutant
  caretaker's own delay stays `match_rules.reconnect_grace_s` (sim_ai).
