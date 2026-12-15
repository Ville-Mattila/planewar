class_name AlertJump extends RefCounted
## What tapping a feed row does (docs/06 s7.4): Tactical / Commander jump (s5.4) and select the subject, no command;
## Chase puts the alert in the PiP for `feed_pip_s`; peek releases (safety handoff) and then jumps. Pure.

enum Context { CHASE, TACTICAL, COMMANDER, PEEK }
enum Action { JUMP_SELECT, PIP, RELEASE_THEN_JUMP }

var action: Action = Action.JUMP_SELECT
var pos: Vector3 = Vector3.ZERO
var select_id: int = 0   ## 0 = select nothing
var pip_s: float = 0.0


## `core_pos` / `core_id` are the local team's Core (jump target "Core").
static func plan(item: AlertItem, ctx: Context, core_pos: Vector3, core_id: int) -> AlertJump:
	var p: AlertJump = AlertJump.new()
	var to_core: bool = AlertDefs.jump(item.kind) == "Core"
	p.pos = core_pos if to_core else item.pos
	p.select_id = core_id if to_core else item.subject
	match ctx:
		Context.CHASE:
			p.action = Action.PIP
			p.pip_s = RtsParams.param("feed_pip_s")
		Context.PEEK:
			p.action = Action.RELEASE_THEN_JUMP
		_:
			p.action = Action.JUMP_SELECT
	return p
