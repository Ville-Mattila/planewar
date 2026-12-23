# server/handoff - MODULE.md

Contract for `HandoffFlow` (NET-19; 04 s5.4, s5.5; 05 C8-C15; R0 C2-08, B.10 A-44 / A-45, B.11 A-61). `server/MODULE.md` is
near its 300-line cap, so the hand-off flows have their own file. A change to "Public API" or "Invariants" is a contract
change: contract tests first, same PR (ADR-11); `tools/gen_module_api.py --check` must pass; <= 300 lines (ADR-14).

| Field | Value |
|---|---|
| Responsibility | The server side of possess, release, death, hand-over, ceiling, silent pilot and disconnect: the slot's possession and epoch from the sim's events, POSSESS_ACK / RELEASED to the pilot concerned, fresh pilot input into the sim, player gone / back. Not here: the rules of who may possess what (`ControlMachine`), the EVENTS (EventRouter), the grace timer, Adjutant takeover and PLAYER_STATUS (NET-20) |
| Lane owner tier | Opus |
| May depend on | as `server` |
| Must never touch | as `server`; no Nodes, `await`, `Thread` |
| Autoloads used | None |
| Status | implemented (NET-19) |

## Public API

```gdscript
class_name HandoffFlow extends RefCounted             # server/handoff/handoff_flow.gd: one per ServerSession
const NO_ORDER: int; const NOT_ACKED: int             # 255 (POSSESS_ACK.saved_order_kind: none); -1 (ServerPeer.acked_epoch)
var acks_sent: int; var released_sent: int
func track(s: ServerSession, events: Array[SimEvent]) -> void   # after the step: possession, epoch, RELEASED queued
func send(s: ServerSession, t: int) -> void           # after ServerFeed.send_world, before route
static func last_flown_tick(t: int, reason: int) -> int
static func fill_ack(world: SimWorld, id: int, epoch: int, t: int, out: PossessAck) -> bool
static func feed_pilot(s: ServerSession, p: ServerPeer, sim_tick: int) -> void
static func leave(s: ServerSession, p: ServerPeer) -> void;  static func rejoin(s: ServerSession, p: ServerPeer) -> void
```

## Invariants

- H1 POSSESS_ACK (pilot only) carries the entity's exact state at the end of the tick it names and the slot's epoch. It is
  sent once per connection and epoch: in the tick of the possession, or with the join KEYFRAME (after it) when the
  possession is older than the join.
- H2 RELEASED (pilot only) is sent for every end of an acknowledged possession, with the `ReleaseReason` of the sim's event
  and the new pilot for HANDOVER (else 255). Its tick is the last one flown under the epoch: the event's tick for DEATH and
  MATCH, one less otherwise, so a hand-over is RELEASED T and POSSESS_ACK T + 1.
- H3 Per peer and tick: KEYFRAME block, RELEASED, POSSESS_ACK, EVENTS. The pilot knows the reason before the event.
- H4 One owner of the C13 decay (R0 A-61): the sim. Only an input that arrived is applied; a missing one leaves the slot
  silent, and `ControlMachine` decays for DECAY_TICKS ticks, then flies LINK_BRIDGE. The decayed inputs and `bridge` of
  `InputBuffer.take` are not consumed. The unit stays POSSESSED; the first fresh input takes it back.
- H5 An input of an old epoch never reaches the sim: a possession restarts the slot's InputBuffer on its epoch.
- H6 A closed link (transport, LEAVE, timeout, kick) is `SimWorld.remove_player` before the next step: the RELEASED(DISCONNECT) event
  goes to the team and the unit flies SAFETY. A connection that takes the seat makes the player connected again.

## Data owned

`ServerPeer.acked_epoch` and, inside one tick, the queued RELEASED messages. `ServerSession.possessed` / `epoch` are written here.

## Events emitted / consumed

No signals. Consumes POSSESSED and RELEASED of the tick's drained events.

## Performance budget

Part of 03 s4.2 row 12. O(peers + events) per tick, nothing per entity. 04 s4.6 bandwidth: 60 B per possession, 13 B per release.

## Test entry points

`godot/test/net/server/test_handoff.gd` (handoff_test, 04 s15.2) on `handoff_rig.gd`: each flow's channel-3 sequence for the
pilot and a teammate at 150 ms RTT, the hand-over dive also at TARGET. The prediction suites (`godot/test/net/test_prediction*.gd`)
fly on the same path.

## How to add X

A new `ReleaseReason`: append it in the sim and `Protocol`, decide in `last_flown_tick` whether the tick was flown, and add a
sequence case to `test_handoff.gd`.

## Open items

- needs sim: WRECK_SPAWNED never reaches a team's client. It has roster scope (04 s3.6), and a wreck made in step 9 has no
  `hash_cell` until the next step 7, so Vision cannot see it in its spawn tick. The wreck itself arrives by ENTITY_META.
- The grace timer, takeover, PLAYER_STATUS and reconnect by secret are `server/reconnect` (NET-20); `leave` skips a
  peer a reconnect `replaced`.
- A round trip above about 330 ms gives one LINK_WEAK per possession: the first input arrives after DECAY_TICKS.
