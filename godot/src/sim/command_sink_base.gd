class_name CommandSinkBase extends RefCounted
## Abstract command sink (05 s1.3): `SimWorld` passes its implementation (`SimSink`) to `SimAiHook.on_tick`;
## campaign's `MissionRuntime` receives one. The base refuses everything.


## Submits a command as if through `SimWorld.apply_command` (queued, validated, rate-limited).
func submit(_cmd: Command) -> CommandResult:
	var r: CommandResult = CommandResult.new()
	r.code = CommandResult.Code.REJECTED_NO_RIGHTS
	return r


## Writes `input` into the entity's input slot; false if the entity is POSSESSED or dead (S11).
func drive(_id: int, _input: PilotInput) -> bool:
	return false


## Writes the replicated `ai_tag` u8 of a live entity.
func set_ai_tag(_id: int, _tag: int) -> void:
	pass


## Ends an AI-executed overlay (SAFETY / RECOVER_CEILING) in the replicated overlay byte of a live entity (TA-59);
## LINK_BRIDGE is the sim's own and is left alone. The base does nothing.
func end_overlay(_id: int) -> void:
	pass


## AI-29 (05 s8 Feed): an Adjutant action by slot `player` of `team` with the queued or placed def `def_id` at `pos`:
## the sim emits `ALERT(AlertKind.ADJUTANT, b = def_id)` with `player` in `extra[0]`. The base does nothing.
func adjutant_alert(_team: int, _player: int, _def_id: int, _pos: Vector3) -> void:
	pass


## The world's Pathing (R0 B.11 A-55): `sim_ai`'s only route to request / status / result / release. A request is a
## write (it queues work that step 3b advances under the tick budget), hence the sink and not the read-only SimView.
## The base has none (null).
func pathing() -> Pathing:
	return null


## AI-15 (R0 B.11 A-61, B.20 A-108): the brain completes the standing head order of a live entity (C4: pop, ORDER_DONE,
## ORDERED or AUTO). False when the entity is dead or has no standing head. The base refuses.
func complete_head(_id: int) -> bool:
	return false


## AI-15: the standing head of a live entity is impossible (C5: pop, ORDER_FAILED(reason), the heads behind it
## revalidated); `reason` is a `ControlMachine.OrderFail`. False when the entity is dead or has no standing head.
func fail_head(_id: int, _reason: int) -> bool:
	return false


## AI-15 (R0 A-186.3): the brain records the PATROL leg index it is flying to on the standing head, so it survives
## possession (05 s2.5). False when the entity is dead, has no standing head or is POSSESSED (the saved order stays
## untouched). No event. The base refuses.
func set_head_progress(_id: int, _value: int) -> bool:
	return false
