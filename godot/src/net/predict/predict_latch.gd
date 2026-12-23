class_name PredictLatch extends RefCounted
## The client's copy of the A-164 held-DOCK latch (R0 B.34 A-165): a DOCK edge whose claim hooks a wreck spends the
## press, so auto-dock is skipped on every later tick while that press stays held. Set from the client's own predicted
## claim, confirmed by TETHERED(wreck, own ship) stamped with the edge tick, cleared by a complete snapshot at or after the
## edge tick without that pair (EVENTS of tick T follow its SNAPSHOT, R0 A-180, so the first snapshot at or after it is the
## earliest that can show the pair missing). No server echo; a mismatch is an ordinary reconciliation.

var tick: int = -1                          ## the edge tick believed to have hooked, -1 none
var end: int = -1                           ## first tick after `tick` whose input lacks DOCK, -1 while still held
var confirmed: bool = false


func reset() -> void:
	tick = -1
	end = -1
	confirmed = false


## Latch at edge tick `t`; `end` from the inputs the ring already holds up to `newest`.
func set_at(t: int, ring: PredictRing, newest: int) -> void:
	tick = t
	end = -1
	for k: int in range(t + 1, newest + 1):
		if (ring.buttons_of(k) & PilotInput.DOCK) == 0:
			end = k
			return


## A new tick's input: a release of DOCK after the edge ends the hold.
func note_input(t: int, buttons: int) -> void:
	if tick >= 0 and end < 0 and t > tick and (buttons & PilotInput.DOCK) == 0:
		end = t


## Salvage.dock_spent for tick `t`.
func spent(t: int) -> bool:
	return tick >= 0 and t > tick and (end < 0 or t < end)


## The W12 edge: DOCK in tick t's input and not in t - 1's (InputSlots.dock_edge, from the client's own history).
static func edge(ring: PredictRing, t: int) -> bool:
	return (ring.buttons_of(t) & PilotInput.DOCK) != 0 and (ring.buttons_of(t - 1) & PilotInput.DOCK) == 0
