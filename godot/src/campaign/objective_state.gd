class_name ObjectiveState extends RefCounted
## Progress of one mission objective (02 s16.3), what the "Mission objectives" widget reads (`MissionRuntime.objective_states`).
## `DONE` and `FAILED` latch. A constraint (PROTECT, NO_EVENT) stays PENDING while it holds and is settled when the mission ends.

enum Status { PENDING, DONE, FAILED }

var id: StringName = &""
var kind: StringName = &""
var optional: bool = false
var assist: StringName = &""              ## "economy", "pilot" or ""
var constraint: bool = false
var status: Status = Status.PENDING
var progress: float = 0.0                 ## 0..1 for the HUD bar
var done_at_s: float = -1.0               ## mission seconds when it went DONE, -1 before
var params: Dictionary = {}
## Evaluator scratch (not part of the HUD contract).
var count: int = 0
var index: int = 0
var acc_s: float = 0.0
var phase: int = 0
var seen: Dictionary = {}                 ## ids already counted (ENEMY_DELIVERS)


func is_pending() -> bool:
	return status == Status.PENDING


func complete(t_s: float) -> void:
	if status == Status.PENDING:
		status = Status.DONE
		progress = 1.0
		done_at_s = t_s


func fail() -> void:
	if status == Status.PENDING:
		status = Status.FAILED


## Progress as have / need clamped to 0..1.
func set_ratio(have: float, need: float) -> void:
	if status == Status.PENDING:
		progress = clampf(have / need, 0.0, 1.0) if need > 0.0 else 1.0
