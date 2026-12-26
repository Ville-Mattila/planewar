class_name AttackHead extends RefCounted
## The ATTACK head of a ship brain (05 s3.2 ATTACK row, R0 B.41 A-199 (4); AI-59), called by `DartModes.think_attack`: flies
## the fight (DartCombat on a ship, AttackRun on a ground unit, structure or point) and ends the order the tick it is over.
##   complete: the target is dead (a run in its EGRESS flies that out first); a ground point was attacked once: the run is
##     flown (bombs: the full salvo) or, for a rocket ship, `attack_gun_duration_s` has passed since its gun opened fire;
##   fail INVALID_TARGET: the team has not seen the target for `ghost_timeout_s` (from the order's first think when never),
##     it is the own team's now, or it is a ship and this class has no air-to-air weapon (Bomber);
##   fail NO_AMMO: nothing left to attack it with (gun and rockets on a ship; the run's rounds otherwise), then RETURN.
## Passes flown with an entity target still standing, or on a point without a bomb or a shot released, is not over: the run
## starts again. An aborted run, and every run of a class with `return_after` (Bomber), goes home first with the order
## standing (RETURN prepended, it resumes after service).
## A structure out of sight is attacked at its place (R0 A-219); while a target that can move is out of sight the ship flies
## its AUTO behaviour under the order. `wants_return` tells the brain to send the system RETURN in the same think. State is
## AiState only: `form_order` = the tick the target was last seen (an ATTACK ship has no escort state), `burst_tick` = the
## first gun shot of a point attack, the run's and the fight's own fields.

const OPEN: int = -2   ## `verdict`: the order goes on
const DONE: int = -1   ## `verdict`: the target is dead

var return_after: bool = false   ## the Bomber: RETURN after every attack, whatever its end (05 s6.4)
var wants_return: bool = false   ## scratch of the think: the brain submits the system RETURN now
var stats_ends: int = 0          ## ATTACK heads completed or failed here

var _run: AttackRun
var _combat: DartCombat
var _prm: DartParams
var _sink: CommandSink = null


func _init(params: DartParams, run: AttackRun, combat: DartCombat) -> void:
	_prm = params
	_run = run
	_combat = combat


## The clock of `ghost_timeout_s` starts (a new ATTACK head, a release from possession).
static func mark_seen(st: AiState, s: int, tick: int) -> void:
	st.form_order[s] = tick


## A release under an ATTACK (OE2): the clocks start again, the ghost's and, on a ground point, the gun fire's.
static func released(st: AiState, s: int, head: OrderSpec, tick: int) -> void:
	mark_seen(st, s, tick)
	if head.target == 0:
		st.burst_tick[s] = 0


## 05 s3.2 for an entity target, every brain (ships, Siege Crawler, towers): OPEN, DONE (dead: complete) or the OrderFail
## INVALID_TARGET (unseen for `ghost` ticks since `last_seen`, or the own team's now). Ownership is read only while seen.
## `travels` (ships, Siege Crawler): a structure or site is not lost by being unseen, the unit attacks its place (R0 A-219).
static func verdict(t: int, team: int, seen: bool, last_seen: int, ghost: int, view: SimView, tick: int, travels: bool = false) -> int:
	if not view.alive(t):
		return DONE
	if view.team(t) == team if seen else (tick - last_seen >= ghost and not (travels and fixed(t, view))):
		return ControlMachine.OrderFail.INVALID_TARGET
	return OPEN


## `t` stands and cannot move: a structure or site. Its place is known without seeing it: the order was given on it (R0 A-219).
static func fixed(t: int, view: SimView) -> bool:
	return view.def_kind(t) == EntityStore.K_STRUCTURE


## One think under the ATTACK `head`: the fight's mode, or NONE when the ship flies its AUTO behaviour (`DartModes`).
func think(id: int, s: int, m: int, head: OrderSpec, view: SimView, st: AiState, sink: CommandSink, tick: int) -> int:
	_sink = sink
	var t: int = head.target
	if t == 0:
		return _point(id, s, m, head.point, view, st, tick)
	if not view.alive(t):
		if m == AiTag.Tag.BOMB and st.target[s] == t and AttackRun.step_of(st, s) == AttackRun.Step.EGRESS \
				and _run.think(id, t, view, st, tick) != AttackRun.Step.DONE:
			return AiTag.Tag.BOMB
		return _end(id, s, -1, return_after or (_ran(s, st) and _run.rounds(id, view) <= 0), st)
	var seen: bool = view.visible_to(view.team(id), t)
	if seen:
		mark_seen(st, s, tick)
	var v: int = verdict(t, view.team(id), seen, st.form_order[s], _prm.ghost_ticks, view, tick, true)
	if v != OPEN:
		return _end(id, s, v, return_after, st)
	if view.def_kind(t) == EntityStore.K_SHIP:
		return _ship(id, s, m, t, seen, view, st, tick)
	return _ground(id, s, m, t, seen, view, st, tick)


func _ship(id: int, s: int, m: int, t: int, seen: bool, view: SimView, st: AiState, tick: int) -> int:
	if not _prm.has_gun and not _prm.has_rockets:
		return _end(id, s, ControlMachine.OrderFail.INVALID_TARGET, return_after, st)
	if view.ammo(id) <= 0 and view.rockets(id) <= 0:
		return _end(id, s, ControlMachine.OrderFail.NO_AMMO, true, st)
	var fights: bool = DartModes.is_combat(m)
	if seen and st.target[s] != t:
		st.set_target(s, t)   # AUTO had picked another one while it was out of sight
		fights = false
	if seen or (fights and st.target[s] == t):
		var cm: int = _combat.think(id, m if fights else AiTag.Tag.INTERCEPT, view, st, tick)
		if cm != AiTag.Tag.NONE:
			return cm
	return AiTag.Tag.NONE


func _ground(id: int, s: int, m: int, t: int, seen: bool, view: SimView, st: AiState, tick: int) -> int:
	if m != AiTag.Tag.BOMB or st.target[s] != t:
		if not seen and not fixed(t, view):
			return AiTag.Tag.NONE   # it may be anywhere: no aim point to fly at (vision only)
		if _run.left(id, t, view, st) <= 0:
			return _end(id, s, ControlMachine.OrderFail.NO_AMMO, true, st)
		st.set_target(s, t)
		_run.begin(id, view, st, view.pos(t), tick)
	if _run.think(id, t, view, st, tick) != AttackRun.Step.DONE:
		return AiTag.Tag.BOMB
	if _run.left(id, t, view, st) <= 0:
		return _end(id, s, ControlMachine.OrderFail.NO_AMMO, true, st)
	if return_after or (st.bflags[s] & AttackRun.F_ABORTED) != 0:
		return _leave(s, true, st)
	_run.begin(id, view, st, st.goal[s], tick)
	return AiTag.Tag.BOMB


func _point(id: int, s: int, m: int, at: Vector3, view: SimView, st: AiState, tick: int) -> int:
	if m != AiTag.Tag.BOMB or st.target[s] != 0:
		if _run.left(id, 0, view, st) <= 0:
			return _end(id, s, ControlMachine.OrderFail.NO_AMMO, true, st)
		st.set_target(s, 0)
		st.burst_tick[s] = 0
		_run.begin(id, view, st, at, tick)
	var spent: bool = _run.rockets and st.burst_tick[s] != 0 and tick - st.burst_tick[s] >= _prm.gun_ticks
	if _run.think(id, 0, view, st, tick) != AttackRun.Step.DONE and not spent:
		return AiTag.Tag.BOMB
	var left: int = _run.left(id, 0, view, st)
	var hit: bool = st.burst_tick[s] != 0 if _run.rockets else (st.bflags[s] & AttackRun.F_RELEASED) != 0
	if left > 0 and ((st.bflags[s] & AttackRun.F_ABORTED) != 0 or (return_after and not hit)):
		return _leave(s, true, st)
	if hit or left <= 0:
		return _end(id, s, -1 if hit else ControlMachine.OrderFail.NO_AMMO, return_after or left <= 0, st)
	_run.begin(id, view, st, at, tick)   # flown without a shot at the point: not attacked yet
	return AiTag.Tag.BOMB


# The current AttackRun step is one of a run (it was flown, whatever its end).
static func _ran(s: int, st: AiState) -> bool:
	return AttackRun.step_of(st, s) != AttackRun.Step.NONE


# The order is over (`reason` -1: complete, else the OrderFail); this think flies on in AUTO, the next one takes the next head.
func _end(id: int, s: int, reason: int, home: bool, st: AiState) -> int:
	stats_ends += 1 if AiBrain.end_head(id, st, _sink, reason) else 0
	return _leave(s, home, st)


# Out of the fight: no target, no run; `home`: the brain sends the system RETURN in this think.
func _leave(s: int, home: bool, st: AiState) -> int:
	wants_return = home
	st.set_target(s, 0)
	st.sub[s] = 0
	return AiTag.Tag.NONE
