class_name PilotMarks extends RefCounted
## R0 B.45 A-221: which enemies a unit possessed by the player has hit lately, so that a `pilot` DESTROY also credits the
## kill when another unit of the player's team finishes them. Marks live in `MissionContext.marks` and only while a `pilot`
## DESTROY is pending with the Pilot-assist option off.


## The tick's HITs, before any objective reads its DEATHs. The attacker's possessor is the previous tick's (C7).
static func read(states: Array[ObjectiveState], ctx: MissionContext) -> void:
	if not _wanted(states, ctx):
		return
	for e: SimEvent in ctx.events:
		if e.kind == SimEvent.Kind.HIT and e.value > 0.0 and ctx.snap.possessor_of(e.b) == ctx.slot:
			ctx.marks[e.a] = e.tick


static func covers(ctx: MissionContext, death: SimEvent) -> bool:
	if not ctx.marks.has(death.a):
		return false
	var hit_tick: int = ctx.marks[death.a]
	return death.tick - hit_tick <= ctx.window_ticks


## After the objectives: forgets the dead, the stale and, with no `pilot` DESTROY left, everything.
static func drop(states: Array[ObjectiveState], ctx: MissionContext) -> void:
	if not _wanted(states, ctx):
		ctx.marks.clear()
		return
	for e: SimEvent in ctx.events:
		if e.kind == SimEvent.Kind.DEATH:
			var _gone: bool = ctx.marks.erase(e.a)
	for id: int in ctx.marks.keys():
		var hit_tick: int = ctx.marks[id]
		if ctx.view.tick() - hit_tick > ctx.window_ticks:
			var _old: bool = ctx.marks.erase(id)


static func _wanted(states: Array[ObjectiveState], ctx: MissionContext) -> bool:
	if ctx.pilot_assist:
		return false
	return states.any(func(s: ObjectiveState) -> bool: return s.is_pending() and s.kind == &"DESTROY" and s.assist == &"pilot")
