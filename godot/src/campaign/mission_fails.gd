class_name MissionFails extends RefCounted
## Fail conditions (02 s16.3, GD-29). Each `step` updates one `ObjectiveState` whose params are the fail entry's; a tripped
## entry has status FAILED. `step_events` runs against the previous snapshot, `step_state` after the snapshot refresh.


static func step_events(st: ObjectiveState, ctx: MissionContext) -> void:
	if not st.is_pending():
		return
	match String(st.kind):
		"CORE_LOST":
			for e: SimEvent in ctx.events:
				if e.kind == SimEvent.Kind.PLAYER_ELIMINATED and e.a == ctx.slot:
					st.fail()
		"ALLY_CORE_LOST":
			for e: SimEvent in ctx.events:
				if e.kind == SimEvent.Kind.PLAYER_ELIMINATED and e.a != ctx.slot and e.team == ctx.team and _slot_ok(st, e.a):
					st.fail()
		"ENTITY_LOST":
			_entity_lost(st, ctx)


static func step_state(st: ObjectiveState, ctx: MissionContext) -> void:
	if not st.is_pending():
		return
	match String(st.kind):
		"CORE_LOST":
			if ctx.view.player_state(ctx.slot).eliminated:
				st.fail()
		"POWER_BELOW":
			_power_below(st, ctx)
		"TIME_UP":
			if ctx.t_s >= ctx.num(st.params, "s", 0.0):
				st.fail()
		"ENEMY_DELIVERS":
			_enemy_delivers(st, ctx)


static func _slot_ok(st: ObjectiveState, slot: int) -> bool:
	return not st.params.has("slot") or slot == roundi(Def.num(st.params["slot"]))


## `count` (default 1) of the team's entities of `def` (any when absent) die.
static func _entity_lost(st: ObjectiveState, ctx: MissionContext) -> void:
	var want: int = ctx.def_param(st.params, "def")
	for e: SimEvent in ctx.events:
		if e.kind == SimEvent.Kind.DEATH and e.team == ctx.team and want != -2 and (want == -1 or ctx.snap.def_of(e.a) == want):
			st.count += 1
	if st.count >= ctx.count_param(st.params):
		st.fail()


## Power ratio under `ratio` for `seconds` in a row once `after_s` has passed.
static func _power_below(st: ObjectiveState, ctx: MissionContext) -> void:
	if ctx.t_s >= ctx.num(st.params, "after_s", 0.0) and ctx.stock.z < ctx.num(st.params, "ratio", 0.0):
		st.acc_s += ctx.dt_s
	else:
		st.acc_s = 0.0
	if st.acc_s >= ctx.num(st.params, "seconds", 0.0):
		st.fail()


## `count` distinct enemy units of `def` (required; near the feature when given) that unload: cargo > 0 last tick, 0 now, still
## alive. Structures never count: an Ice Extractor emptying its buffer into a Hauler is not a delivery.
static func _enemy_delivers(st: ObjectiveState, ctx: MissionContext) -> void:
	var want: int = ctx.def_param(st.params, "def")
	if want < 0 or DefRanges.kind_of(want) == DefRanges.K_STRUCTURE:
		return
	for id: int in ctx.snap.prev_cargo:
		if st.seen.has(id) or not ctx.snap.has(id) or ctx.snap.cargo.has(id) or ctx.snap.team_of(id) == ctx.team:
			continue
		if ctx.snap.def_of(id) == want and ctx.near(st.params, ctx.view.pos(id)):
			st.seen[id] = true
	st.count = st.seen.size()
	if st.count >= ctx.count_param(st.params):
		st.fail()
