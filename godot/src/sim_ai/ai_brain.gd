class_name AiBrain extends RefCounted
## Class brain contract (05 s4.3): one instance per unit class, driven in batches by `AiDriver`. The base does nothing,
## which is also what scheduling-overhead perf tests use. Overrides keep all per-entity data in `AiState` arrays.

const HEAD_ENDED: int = -2   ## `AiState.order_tick`: this brain ended the head; the next one is new whatever its issue tick


## AI-59 (R0 B.41 A-199): the one way a brain ends the head order of `id`: `complete_head` (`reason` -1) or
## `fail_head(reason)`, an OrderFail. True: it is popped, and the next think takes the next head as a new order even when it
## was issued in the same tick (its order edge clears the arrival and run flags). False: the order stands (a lone MOVE, C4).
static func end_head(id: int, st: AiState, sink: CommandSink, reason: int = -1) -> bool:
	if sink == null or not (sink.complete_head(id) if reason < 0 else sink.fail_head(id, reason)):
		return false
	st.order_tick[EntityId.slot(id)] = HEAD_ENDED
	return true


## Think slice for the `n` entity ids in `ids[0..n)` that are due this tick (scratch array: do not keep it).
func think_batch(_ids: PackedInt32Array, _n: int, _view: SimView, _st: AiState, _sink: CommandSink, _tick: int) -> void:
	pass


## Act every tick for all `ids` of the class (POSSESSED / dead ones are refused by `sink.drive`, S11).
func act_batch(_ids: PackedInt32Array, _view: SimView, _st: AiState, _sink: CommandSink) -> void:
	pass


## One Commander / Adjutant think for bot `slot` of difficulty `tier` (0 easy .. 3 brutal), on its staggered tick.
func think_bot(_slot: int, _tier: int, _tick: int, _view: SimView, _sink: CommandSink) -> void:
	pass


## AI-13: the driver's `Rng.fork(&"ai")` stream, bound on `set_brain` and again after `deserialize` (which replaces the
## stream object); a brain that draws (aim error, 05 s6.2) keeps this reference and never another source.
func bind_rng(_rng: Rng) -> void:
	pass


## AI-14: the driver's per-team intel (05 s6 "the team's threat map through a read-only sampler"; AI-22 TeamIntel),
## bound on `set_brain` and `set_intel` (null: none). A brain reads `threat_map(team)` / `perception(team)` only.
func bind_intel(_intel: TeamIntel) -> void:
	pass


## AI-17: true when `AiState.tower_target_count` should count this class's targets (the tower brain: the 05 s6.8 crowd
## term). `AiDriver.set_brain` declares the class on `AiState.counted_class`.
func counts_targets() -> bool:
	return false


## AI-18: true when the driver should hand this class's entities the BOMB_IMPACT events (`on_impact`).
func hears_impacts() -> bool:
	return false


## AI-45: true for the flying-ship brains: the driver records service-pause ALERTs (`DockedMode.note_alert`) for their entities only.
func hears_service_pause() -> bool:
	return false


## AI-18: one drained BOMB_IMPACT (`ev.pos`, `ev.team` = the bomb's team) for registered entity `id` of this class,
## before the tick's thinks; true = wake `id` (the driver's rate-limited wake). Per-entity effects go to AiState only.
func on_impact(_id: int, _ev: SimEvent, _st: AiState) -> bool:
	return false


## AI-23: the S4 bytes of a brain that keeps state of its own (the Commander's book runs); `AiDriver` writes the bot brain's
## bytes after the intel section. The per-class brains keep their state in `AiState` and leave these as they are.
func serialize() -> PackedByteArray:
	return PackedByteArray()


## Restores `serialize` bytes; false refuses them (the driver then refuses the whole blob).
func deserialize(_bytes: PackedByteArray) -> bool:
	return true


## AI-15: true when the driver should hand this class's entities the SALVAGE_DELIVERED events (`on_salvage`).
func hears_salvage() -> bool:
	return false


## AI-15: one drained SALVAGE_DELIVERED (`ev.a` = the hauler `id`, a registered entity of this class), before the tick's
## thinks; true = wake `id`. Per-entity effects go to AiState only (the order completes at the next think).
func on_salvage(_id: int, _ev: SimEvent, _st: AiState) -> bool:
	return false


## AI-34: binds a campaign script to bot `_slot` (the Commander brain); false for every other brain.
func set_bot_script(_slot: int, _script_id: StringName) -> bool:
	return false
