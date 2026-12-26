class_name ObjectiveEvents extends RefCounted
## Event-driven objective kinds (02 s16.3, GD-29): each `step` reads this tick's `SimEvent`s and updates one `ObjectiveState`.
## Param names are the ones `MissionDef` checks; counts default to 1.

const _MANUAL_FLAG: int = 1                ## LANDING extra[2] bit0 (sim/MODULE.md): manual landing
const _GRADE_CRASH: int = 0
const _GRADE_AUTO: int = 6
const _RELEASED_BY_PLAYER: int = 0         ## RELEASED extra[0] (sim ReleaseReason PLAYER; 1 is DEATH)


static func step(st: ObjectiveState, ctx: MissionContext) -> void:
	if not st.is_pending():
		return
	match String(st.kind):
		"TAKE_OFF":
			_tally(st, ctx, SimEvent.Kind.LAUNCHED, 1.0, _launched)
		"LAND":
			_tally(st, ctx, SimEvent.Kind.LANDING, 1.0, _landed)
		"DESTROY":
			_tally(st, ctx, SimEvent.Kind.DEATH, float(ctx.count_param(st.params)), _destroyed)
		"BUILD":
			_tally(st, ctx, SimEvent.Kind.BUILD_DONE, float(ctx.count_param(st.params)), _built)
		"PRODUCE":
			_tally(st, ctx, SimEvent.Kind.SPAWN, float(ctx.count_param(st.params)), _produced)
		"CAPTURE":
			_tally(st, ctx, SimEvent.Kind.ALERT, float(ctx.count_param(st.params)), _captured)
		"POSSESS":
			_tally(st, ctx, SimEvent.Kind.POSSESSED, float(ctx.count_param(st.params)), _possessed)
		"RELEASE":
			_tally(st, ctx, SimEvent.Kind.RELEASED, float(ctx.count_param(st.params)), _released)
		"DOCK_IN":
			_tally(st, ctx, SimEvent.Kind.DOCKED, float(ctx.count_param(st.params)), _docked)
		"TOW_SALVAGE":
			_salvage(st, ctx)
		"NO_EVENT":
			_no_event(st, ctx)
		"CAMERA_TIER":
			if ctx.tiers_seen.has(StringName(str(st.params.get("tier", "")))):
				st.complete(ctx.t_s)


## Counts the events of `kind` that `accept` takes; DONE at `need`.
static func _tally(st: ObjectiveState, ctx: MissionContext, kind: SimEvent.Kind, need: float, accept: Callable) -> void:
	for e: SimEvent in ctx.events:
		if e.kind != kind:
			continue
		var ok: bool = accept.call(st, ctx, e)
		st.count += 1 if ok else 0
	st.set_ratio(float(st.count), need)
	if float(st.count) >= need:
		st.complete(ctx.t_s)


static func _launched(_st: ObjectiveState, ctx: MissionContext, e: SimEvent) -> bool:
	return ctx.owner_of(e.a) == ctx.slot


static func _docked(st: ObjectiveState, ctx: MissionContext, e: SimEvent) -> bool:
	return ctx.owner_of(e.a) == ctx.slot and ctx.near(st.params, e.pos)


## mode auto / manual / any; a `min_grade` demands a manual landing at or above it; a CRASH never counts.
static func _landed(st: ObjectiveState, ctx: MissionContext, e: SimEvent) -> bool:
	if ctx.owner_of(e.a) != ctx.slot or e.extra.is_empty() or not ctx.near(st.params, e.pos):
		return false
	var grade: int = e.extra[0]
	var manual: bool = e.extra.size() > 2 and (e.extra[2] & _MANUAL_FLAG) != 0
	var mode: String = str(st.params.get("mode", "any"))
	if grade == _GRADE_CRASH or (mode == "auto" and manual) or (mode == "manual" and not manual):
		return false
	if st.params.has("min_grade"):
		return manual and grade != _GRADE_AUTO and grade >= MissionDef.GRADE_NAMES.find(str(st.params["min_grade"]))
	return true


static func _destroyed(st: ObjectiveState, ctx: MissionContext, e: SimEvent) -> bool:
	var p: Dictionary = st.params
	var want: int = ctx.def_param(p, "def")
	var victim_def: int = ctx.snap.def_of(e.a)
	if want == -2 or (want >= 0 and victim_def != want) or e.team == ctx.team or not ctx.near(p, e.pos):
		return false
	if p.has("owner") and ctx.snap.owner_of(e.a) != roundi(ctx.num(p, "owner", -1.0)):
		return false
	return _credited(st, ctx, e)


## Kills by anything on the player's team count, except a `pilot`-tagged objective: only a unit the player possessed
## or a team unit's kill of a victim that unit of the player's hit a moment ago (A-221), or any team unit when the
## Pilot-assist option is on (C3-10).
static func _credited(st: ObjectiveState, ctx: MissionContext, death: SimEvent) -> bool:
	if ctx.snap.team_of(death.b) != ctx.team:
		return false
	if st.assist == &"pilot" and not ctx.pilot_assist:
		return ctx.snap.possessor_of(death.b) == ctx.slot or PilotMarks.covers(ctx, death)
	return true


static func _built(st: ObjectiveState, ctx: MissionContext, e: SimEvent) -> bool:
	return e.team == ctx.team and e.b == ctx.def_id_of(st.params.get("def", "")) and ctx.near(st.params, e.pos)


## Made in this tick's step. A unit the mission host places (`SimWorld.spawn_placed`, R0 A-196) or a start kit's enters between two
## steps, so its SPAWN carries the tick before: it was not produced.
static func _produced(st: ObjectiveState, ctx: MissionContext, e: SimEvent) -> bool:
	return e.tick == ctx.view.tick() and e.team == ctx.team and e.b == ctx.def_id_of(st.params.get("def", ""))


static func _captured(st: ObjectiveState, ctx: MissionContext, e: SimEvent) -> bool:
	return e.a == MissionDef.ALERT_NAMES.find("RELAY_CAPTURED") and e.team == ctx.team and ctx.near(st.params, e.pos)


static func _possessed(st: ObjectiveState, ctx: MissionContext, e: SimEvent) -> bool:
	var want: int = ctx.def_param(st.params, "def")
	return e.b == ctx.slot and (want == -1 or ctx.def_of_id(e.a) == want)


static func _released(_st: ObjectiveState, ctx: MissionContext, e: SimEvent) -> bool:
	return e.b == ctx.slot and (e.extra.is_empty() or e.extra[0] == _RELEASED_BY_PLAYER)


static func _salvage(st: ObjectiveState, ctx: MissionContext) -> void:
	for e: SimEvent in ctx.events:
		if e.kind == SimEvent.Kind.SALVAGE_DELIVERED and e.team == ctx.team:
			st.acc_s += e.value
	var need: float = ctx.num(st.params, "amount", 1.0)
	st.set_ratio(st.acc_s, need)
	if st.acc_s >= need:
		st.complete(ctx.t_s)


## A constraint: the named SimEvent.Kind (`event`) or AlertKind (`alert`) of the player's team fails it.
static func _no_event(st: ObjectiveState, ctx: MissionContext) -> void:
	var alert: int = MissionDef.ALERT_NAMES.find(str(st.params.get("alert", "")))
	var kind: int = SimEvent.Kind.ALERT if alert >= 0 else MissionDef.EVENT_NAMES.find(str(st.params.get("event", "")))
	for e: SimEvent in ctx.events:
		if int(e.kind) == kind and (alert < 0 or e.a == alert) and (e.team == ctx.team or e.team < 0):
			st.fail()
			return
