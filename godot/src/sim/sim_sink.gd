class_name SimSink extends CommandSinkBase
## The sim's `CommandSinkBase` (05 s1.3): what `SimWorld` passes to `SimAiHook.on_tick`. `submit` goes through the
## same intake as `SimWorld.apply_command` (validated, rate-limited, applied in step 1 of the next tick); `drive`
## writes a main-range entity's input slot and refuses POSSESSED or dead entities (S11, R0 B.5 rule 2); `pathing`
## hands brains the world's Pathing (R0 B.11 A-55: request / status / result / release, advanced in step 3b).

var _intake: CommandIntake
var _store: EntityStore
var _inputs: InputSlots
var _pathing: Pathing
var orders: ControlOrders = null   ## AI-15: set by SimWorld after construction (`_init` keeps its signature); C4 / C5 for the brains
var events: SimEvents = null       ## AI-29: set by SimWorld after construction; `adjutant_alert`


func _init(intake: CommandIntake, store: EntityStore, inputs: InputSlots, path: Pathing = null) -> void:
	_intake = intake
	_store = store
	_inputs = inputs
	_pathing = path


## An ORDER with FLAG_PREPEND is the AI's system path (TA-59, 05 s2.4): issuer -1, no owner check, no rate token,
## FLAG_PREPEND accepted; every other command is exactly `SimWorld.apply_command`.
func submit(cmd: Command) -> CommandResult:
	if cmd.kind == Command.Kind.ORDER and cmd.payload.size() > 1 and (cmd.payload.decode_u8(1) & OrderSpec.FLAG_PREPEND) != 0:
		return _intake.submit_system(cmd)
	return _intake.submit(cmd)


func drive(id: int, input: PilotInput) -> bool:
	var s: int = EntityId.slot(id)
	if s >= InputSlots.ENTITY_SLOTS or not _store.alive(id):
		return false
	if _store.control_state[s] == ControlMachine.State.POSSESSED:
		return false
	_inputs.set_entity(s, input)
	return true


func set_ai_tag(id: int, tag: int) -> void:
	if _store.alive(id):
		var s: int = EntityId.slot(id)
		_store.ai_tag[s] = tag & 0xFF
		_store.dirty[s] |= EntityStore.DIRTY_CONTROL


func end_overlay(id: int) -> void:
	if not _store.alive(id):
		return
	var s: int = EntityId.slot(id)
	var ov: int = _store.overlay[s]
	if ov == ControlMachine.Overlay.SAFETY or ov == ControlMachine.Overlay.RECOVER_CEILING:
		_store.overlay[s] = ControlMachine.Overlay.NONE
		_store.dirty[s] |= EntityStore.DIRTY_CONTROL


func adjutant_alert(team: int, player: int, def_id: int, pos: Vector3) -> void:
	if events != null:
		var _e: SimEvent = events.emit(SimEvent.Kind.ALERT, AlertKind.Kind.ADJUTANT, def_id, pos, 0.0, team, player)


func pathing() -> Pathing:
	return _pathing


func complete_head(id: int) -> bool:
	return orders != null and _store.alive(id) and orders.complete_head(EntityId.slot(id))


func fail_head(id: int, reason: int) -> bool:
	return orders != null and _store.alive(id) and orders.fail_head(EntityId.slot(id), reason)


func set_head_progress(id: int, value: int) -> bool:
	if orders == null or not _store.alive(id):
		return false
	var s: int = EntityId.slot(id)
	return _store.control_state[s] != ControlMachine.State.POSSESSED and orders.queue.set_progress(s, OrderQueue.STANDING, 0, value)
