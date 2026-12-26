class_name Autosave extends Node
## UX-42 (06 s8, ADR-10): writes the autosave slot of an offline match every `interval_ticks` of match time, and when a
## phone puts the app in the background (06 s9.1). Never after MATCH_END or once the local team is out, so Continue
## does not lead into a finished game.

signal written(err: Error)

var controller: MatchController = null
var interval_ticks: int = 0
var _last_tick: int = 0
var _over: bool = false


static func make(p_controller: MatchController, interval_s: float, tick_hz: int) -> Autosave:
	var a: Autosave = Autosave.new()
	a.controller = p_controller
	a.interval_ticks = maxi(roundi(interval_s * float(tick_hz)), 1)
	a._last_tick = p_controller.tick()
	ScreenKit.on(p_controller.ticked, a._on_ticked)
	return a


func _on_ticked(tick: int) -> void:
	for e: SimEvent in controller.events():
		_over = _over or e.kind == SimEvent.Kind.MATCH_END
	var played: MissionMatchController = controller as MissionMatchController
	if played != null:   # a decided mission is not saved: Continue would lead into it
		_over = _over or played.mission.result() != MissionRuntime.Result.RUNNING
	if tick - _last_tick >= interval_ticks:
		var _a: bool = save_now()


## Writes the slot now; false when there is nothing worth keeping.
func save_now() -> bool:
	if _over or not controller.is_running():
		return false
	_last_tick = controller.tick()
	var team: TeamStateView = controller.view().team_state(controller.setup.slot_of(controller.local_slot()).team)
	if team != null and team.eliminated:
		return false
	written.emit(MatchSaves.write(controller, MatchSaves.AUTOSAVE))
	return true


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED and controller != null:
		var _s: bool = save_now()
