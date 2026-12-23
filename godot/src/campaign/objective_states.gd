class_name ObjectiveStates extends RefCounted
## State-driven objective kinds (02 s16.3, GD-29): each `step` reads `SimView` through the context, once per tick.

const _SECONDS_PER_MIN: float = 60.0
const _DEFAULT_WINDOW_S: float = 60.0


static func step(st: ObjectiveState, ctx: MissionContext) -> void:
	if not st.is_pending():
		return
	var p: Dictionary = st.params
	match String(st.kind):
		"REACH_GATES":
			_gates(st, ctx)
		"CLIMB_TO":
			_climb(st, ctx)
		"PROTECT":
			_protect(st, ctx)
		"HAVE_UNITS":
			var have: int = _count(ctx, p)
			st.set_ratio(float(have), float(ctx.count_param(p)))
			if have >= ctx.count_param(p):
				st.complete(ctx.t_s)
		"INCOME_RATE":
			_income(st, ctx)
		"STOCKPILE":
			var held: float = ctx.stock.y if str(p.get("resource", "ore")) == "ice" else ctx.stock.x
			st.set_ratio(held, ctx.num(p, "amount", 1.0))
			if held >= ctx.num(p, "amount", 1.0):
				st.complete(ctx.t_s)
		"POWER_RATIO":
			_power(st, ctx)
		"HOLD":
			_hold(st, ctx)
		"ORDER":
			_order(st, ctx)
		"SURVIVE_UNTIL":
			var s: float = ctx.num(p, "s", 0.0)
			st.set_ratio(ctx.t_s, s)
			if ctx.t_s >= s:
				st.complete(ctx.t_s)


## Live entities of the player's team matching `def` and `owner` params.
static func _count(ctx: MissionContext, p: Dictionary) -> int:
	var want: int = ctx.def_param(p, "def")
	if want == -2:
		return 0
	var owner: int = ctx.slot if str(p.get("owner", "")) == "player" else -1
	return ctx.snap.count(want, ctx.team, owner)


## Rings in order: the player's possessed ship passes within `radius_m` of the next one (`features` names or `points`).
static func _gates(st: ObjectiveState, ctx: MissionContext) -> void:
	var gates: Array = []
	if st.params.has("features"):
		var names: Array = st.params["features"]
		for n: Variant in names:
			gates.append(ctx.feature(n))
	else:
		var pts: Array = st.params.get("points", [])
		for q: Variant in pts:
			var a: Array = q
			gates.append(Vector3(Def.num(a[0]), Def.num(a[1]), Def.num(a[2])))
	st.set_ratio(float(st.index), float(gates.size()))
	if st.index >= gates.size():
		st.complete(ctx.t_s)
		return
	var r: float = ctx.num(st.params, "radius_m", 0.0)
	var g: Vector3 = gates[st.index]
	for id: int in ctx.possessed_ships():
		if ctx.view.pos(id).distance_to(g) <= r:
			st.index += 1
			break
	st.set_ratio(float(st.index), float(gates.size()))
	if st.index >= gates.size():
		st.complete(ctx.t_s)


## Climb to `min_alt_m`; with `below_m` the objective finishes on the way back under it (M1 "uplink fading").
static func _climb(st: ObjectiveState, ctx: MissionContext) -> void:
	var up: float = ctx.num(st.params, "min_alt_m", 0.0)
	for id: int in ctx.possessed_ships():
		var alt: float = ctx.altitude(ctx.view.pos(id))
		st.set_ratio(alt, up)
		if alt >= up:
			st.phase = 1
		if st.phase == 1 and (not st.params.has("below_m") or alt <= ctx.num(st.params, "below_m", 0.0)):
			st.complete(ctx.t_s)
		return


## Constraint: fewer than `min_alive` of `def` alive (after `from_s`) fails it.
static func _protect(st: ObjectiveState, ctx: MissionContext) -> void:
	if ctx.t_s < ctx.num(st.params, "from_s", 0.0):
		return
	var alive: int = _count(ctx, st.params)
	st.count = alive
	if alive < roundi(ctx.num(st.params, "min_alive", 1.0)):
		st.fail()


## Gross income: the positive stock increments inside a `window_s` window, scaled to a minute. Spending in the same tick
## nets against income, so the figure is a lower bound.
static func _income(st: ObjectiveState, ctx: MissionContext) -> void:
	if not ctx.has_prev:
		return
	var ice: bool = str(st.params.get("resource", "ore")) == "ice"
	var delta: float = (ctx.stock.y - ctx.prev_stock.y) if ice else (ctx.stock.x - ctx.prev_stock.x)
	st.acc_s += maxf(delta, 0.0)
	st.index += 1
	var window_s: float = ctx.num(st.params, "window_s", _DEFAULT_WINDOW_S)
	if float(st.index) >= window_s * float(ctx.tick_hz):
		var rate: float = st.acc_s * _SECONDS_PER_MIN / window_s
		st.set_ratio(rate, ctx.num(st.params, "per_min", 1.0))
		if rate >= ctx.num(st.params, "per_min", 1.0):
			st.complete(ctx.t_s)
		st.acc_s = 0.0
		st.index = 0


## Held from `from_s` to `to_s`: a dip below `min` fails it, reaching `to_s` completes it.
static func _power(st: ObjectiveState, ctx: MissionContext) -> void:
	var from_s: float = ctx.num(st.params, "from_s", 0.0)
	var to_s: float = ctx.num(st.params, "to_s", 0.0)
	if ctx.t_s < from_s:
		return
	if ctx.stock.z < ctx.num(st.params, "min", 1.0):
		st.fail()
		return
	st.set_ratio(ctx.t_s - from_s, to_s - from_s)
	if ctx.t_s >= to_s:
		st.complete(ctx.t_s)


## Cumulative seconds the team owns a `def` structure near the feature (Relay Station, M8).
static func _hold(st: ObjectiveState, ctx: MissionContext) -> void:
	var want: int = ctx.def_param(st.params, "def")
	if want < 0:
		return
	for id: int in ctx.snap.ids:
		if ctx.snap.def_of(id) == want and ctx.snap.team_of(id) == ctx.team and ctx.near(st.params, ctx.view.pos(id)):
			st.acc_s += ctx.dt_s
			break
	var need: float = ctx.num(st.params, "seconds", 1.0)
	st.set_ratio(st.acc_s, need)
	if st.acc_s >= need:
		st.complete(ctx.t_s)


## `count` player units whose standing order is the named `OrderSpec.Kind` (ESCORT, ...), optionally of one `def`.
static func _order(st: ObjectiveState, ctx: MissionContext) -> void:
	var kind: int = MissionDef.ORDER_NAMES.find(str(st.params.get("order", "")))
	var want: int = ctx.def_param(st.params, "def")
	var n: int = 0
	for id: int in ctx.snap.ids:
		if ctx.snap.owner_of(id) != ctx.slot or (want != -1 and ctx.snap.def_of(id) != want):
			continue
		var head: RefCounted = ctx.view.order_head(id)
		var head_kind: int = -1 if head == null else head.get(&"kind")
		n += 1 if head_kind == kind else 0
	st.set_ratio(float(n), float(ctx.count_param(st.params)))
	if n >= ctx.count_param(st.params):
		st.complete(ctx.t_s)
