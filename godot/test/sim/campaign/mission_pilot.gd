class_name MissionPilot extends RefCounted
## GD-30: the scripted input player's hands. Every method flies the possessed unit through `PilotInput`s only (the shared
## `FlightController`, `AimSolver` and `Ballistics` a player's HUD and assists use), one `MissionRun.tick` per input.

const HZ: int = MissionRun.HZ
const R: float = Sphere.PLANET_RADIUS

const SERVICE_STALL_S: int = 10         ## nothing loaded for this long on a pad: nothing more is coming
var run: MissionRun
var cruise: float = 110.0
var _integ: Vector2 = Vector2.ZERO
var _break: bool = false
var _gains: Dictionary = {}          ## def id -> FlightGains
var _st: ProjectileState = ProjectileState.new()


func _init(mission_run: MissionRun) -> void:
	run = mission_run


func pos() -> Vector3:
	return run.view().pos(run.possessed())


func agl(p: Vector3) -> float:
	return p.length() - R - run.w.terrain().height_at(p.normalized())


## Metres between the points under `a` and `b` on the datum.
func ground_m(a: Vector3, b: Vector3) -> float:
	return a.angle_to(b) * R


func world_point(dir: Vector3, agl_m: float) -> Vector3:
	var u: Vector3 = dir.normalized()
	return u * (R + run.w.terrain().height_at(u) + agl_m)


## One tick of flying toward `to` at `speed`, keeping clear of the ground ahead unless `low`.
func steer(to: Vector3, speed: float, low: bool = false, buttons: int = 0) -> void:
	var id: int = run.possessed()
	if id == MissionRun.NONE:
		run.tick()
		return
	var v: SimView = run.view()
	if v.dock_state(id) != 0:
		var lift: PilotInput = PilotInput.new()
		lift.thrust = 1.0
		run.tick(lift)
		return
	var p: Vector3 = v.pos(id)
	var vel: Vector3 = v.vel(id)
	var up: Vector3 = p.normalized()
	var cmd: Vector3 = (to - p).normalized() * speed
	var floor_m: float = 45.0 if low else 90.0
	var near: float = agl(p)
	for ahead_s: float in [1.0, 2.0, 3.0, 4.5, 6.0]:
		near = minf(near, agl(p + vel * ahead_s))
	if near < floor_m:
		cmd = (cmd - up * minf(cmd.dot(up), 0.0) + up * speed * clampf((floor_m - near) / floor_m, 0.2, 1.0)).normalized() * speed
	var inp: PilotInput = PilotInput.new()
	_integ = FlightController.track_velocity(v.basis(id), vel, cmd, up, _flight(v.def_id(id)), _integ, inp)
	inp.buttons |= buttons
	run.tick(inp)


## Flies towards `to`, then straight on, for `seconds`; without a flying Dart the ticks just pass.
func loiter(to: Vector3, seconds: float) -> void:
	for _i: int in roundi(seconds * HZ):
		var id: int = run.possessed()
		if id == MissionRun.NONE or run.view().def_id(id) != run.def_id(&"dart") or run.view().dock_state(id) != 0:
			run.tick()
		else:
			steer(to if pos().distance_to(to) > 500.0 else pos() + run.view().vel(id) * 3.0, 80.0)


## A new beat: a slow player reads the prompt first, and the clumsy one loses the ship once.
func beat(name: StringName) -> void:
	var id: int = run.possessed()
	if run.crash_at == name and id != MissionRun.NONE:
		run.crash_at = &""
		var _k: bool = run.kill(id)
		run.idle(6.0)
	if run.pause_s > 0.0:
		var home: int = run.tagged(&"home_core")
		var mine: int = run.possessed()
		var at: Vector3 = world_point(run.view().pos(home if home != MissionRun.NONE else mine), 250.0) if mine != MissionRun.NONE else Vector3.ZERO
		loiter(at, run.pause_s)


## Thrust off the pad until the ship is airborne above `clear_m`.
func take_off(clear_m: float = 80.0, limit_s: float = 30.0) -> bool:
	_integ = Vector2.ZERO
	for _i: int in roundi(limit_s * HZ):
		var id: int = run.possessed()
		if id == MissionRun.NONE:
			run.tick()
			continue
		if run.view().dock_state(id) == 0 and agl(pos()) >= clear_m:
			return true
		var inp: PilotInput = PilotInput.new()
		inp.thrust = 1.0
		run.tick(inp)
	return false


## Flies to within `radius` of the world point `to`.
func fly_to(to: Vector3, radius: float, limit_s: float = 90.0, speed: float = -1.0) -> bool:
	for _i: int in roundi(limit_s * HZ):
		if run.possessed() != MissionRun.NONE and pos().distance_to(to) <= radius:
			return true
		steer(to, speed if speed > 0.0 else cruise)
	return false


## Climbs (or dives) on a heading until the altitude above the datum passes `alt_m`.
func to_altitude(alt_m: float, limit_s: float = 120.0) -> bool:
	var rising: bool = run.possessed() == MissionRun.NONE or pos().length() - R < alt_m
	for _i: int in roundi(limit_s * HZ):
		if run.possessed() == MissionRun.NONE:
			run.tick()
			continue
		var p: Vector3 = pos()
		if (p.length() - R >= alt_m) == rising:
			return true
		var up: Vector3 = p.normalized()
		var ahead: Vector3 = run.view().vel(run.possessed())
		ahead = (ahead - up * ahead.dot(up)).normalized()
		steer(p + ahead * 300.0 + up * (220.0 if rising else -160.0), cruise)
	return false


## Approaches the pad under `id` and holds DOCK: the auto-dock hover does the touchdown. True once DOCKED.
func dock(pad: int, limit_s: float = 150.0) -> bool:
	var at: Vector3 = run.view().pos(pad)
	var holding: bool = false
	for _i: int in roundi(limit_s * HZ):
		var id: int = run.possessed()
		if id == MissionRun.NONE:
			holding = false
			run.tick()
			continue
		if run.view().dock_state(id) == 2:
			return true
		var p: Vector3 = pos()
		var d: float = ground_m(p, at)
		holding = holding or (d < 130.0 and (p - at).dot(at.normalized()) > 40.0)
		if holding:
			var inp: PilotInput = PilotInput.new()
			inp.buttons = PilotInput.DOCK
			run.tick(inp)
		else:
			steer(at + at.normalized() * 110.0, clampf(d * 0.2, 45.0, cruise), true)
	return false


## Home to the Core pad, serviced, airborne again.
func refit() -> void:
	if dock(run.tagged(&"home_core")):
		wait_service()
		var _t: bool = take_off()


## Sits docked until the ship is full again (fuel, hull, guns, bombs), or until nothing more is loaded for a while (no Ice
## for it); returns at once when not on a pad. (`service_state` 1 only says "docked".)
func wait_service(limit_s: float = 60.0) -> void:
	var held: Vector2i = Vector2i(-1, -1)
	var still: int = 0
	for _i: int in roundi(limit_s * HZ):
		var id: int = run.possessed()
		if id != MissionRun.NONE:
			var v: SimView = run.view()
			if v.dock_state(id) != 2:
				return
			var load_now: Vector2i = Vector2i(v.ammo(id), v.bombs(id))
			still = still + 1 if load_now == held else 0
			held = load_now
			var def: ShipDef = _ship(v.def_id(id))
			var full: bool = load_now.x >= def.primary_ammo and load_now.y >= def.secondary_count
			if v.fuel01(id) >= 0.99 and v.hp01(id) >= 0.99 and (full or still >= SERVICE_STALL_S * HZ):
				return
		run.tick()


## One tick of gun attack on `target` (nose on the lead point, fire when on it); breaks away when too close or low.
func gun_tick(target: int) -> void:
	var id: int = run.possessed()
	if id == MissionRun.NONE or not run.view().alive(target):
		run.tick()
		return
	var v: SimView = run.view()
	var p: Vector3 = v.pos(id)
	var up: Vector3 = p.normalized()
	var tp: Vector3 = v.pos(target)
	var vel: Vector3 = v.vel(id)
	var tvel: Vector3 = v.vel(target)
	var dist: float = p.distance_to(tp)
	var aim: Vector3 = AimSolver.aim_dir(p, vel, tp, tvel, _muzzle(&"gun_dart"))
	if dist > 650.0 or aim == Vector3.ZERO:
		steer(tp + tvel * (dist / cruise) + up * 20.0, cruise)
		return
	_break = _break or dist < 130.0 or agl(p + vel * 2.0) < 30.0
	if _break:
		_break = dist < 350.0
		steer(p + (p - tp).normalized() * 300.0 + up * 120.0, cruise)
		return
	var b: Basis = v.basis(id)
	var local: Vector3 = b.inverse() * aim
	var inp: PilotInput = PilotInput.new()
	inp.pitch = clampf(atan2(local.y, -local.z) * 12.0, -1.0, 1.0)
	inp.yaw = clampf(atan2(-local.x, -local.z) * 12.0, -1.0, 1.0)
	inp.roll = clampf(-b.x.dot(up) * 2.0, -1.0, 1.0)
	var want: float = clampf(tvel.length() + (dist - 300.0) * 0.2, 55.0, 110.0)
	inp.thrust = clampf(0.4 + (want - vel.length()) * 0.05, 0.0, 1.0)
	if vel.length() > want + 20.0:
		inp.buttons = PilotInput.BRAKE
	if local.angle_to(Vector3(0, 0, -1)) < atan2(12.0, dist):
		inp.buttons |= PilotInput.FIRE1
	run.tick(inp)


## Shoots `target` down; false on the time limit or when the player's ship is gone for good.
func gun_down(target: int, limit_s: float = 120.0) -> bool:
	for _i: int in roundi(limit_s * HZ):
		if not run.view().alive(target) or not run.running():
			return true
		var id: int = run.possessed()
		if id != MissionRun.NONE and run.view().dock_state(id) == 2:
			var _t: bool = take_off()
		if id != MissionRun.NONE and (run.view().fuel01(id) < 0.3 or run.view().ammo(id) < 20 or run.view().hp01(id) < 0.4):
			refit()
		gun_tick(target)
	return false


## Level bombing run on a structure: releases one bomb when the sight's impact point is on it.
func bomb(target: int, limit_s: float = 120.0) -> bool:
	var at: Vector3 = run.view().pos(target)
	var up_t: Vector3 = at.normalized()
	var def: ProjectileDef = _projectile(&"bomb")
	var released: bool = false
	for _i: int in roundi(limit_s * HZ):
		if not run.view().alive(target):
			return true
		var id: int = run.possessed()
		if id == MissionRun.NONE:
			run.tick()
			continue
		if run.view().dock_state(id) != 0:
			var _t: bool = take_off()
			continue
		var p: Vector3 = pos()
		var vel: Vector3 = run.view().vel(id)
		var impact: Vector4 = Ballistics.predict_impact(p, vel, def, run.content.rules, run.w.terrain(), 1.0 / 15.0,
				0.25, 60.0, 200, _st)
		var hit: Vector3 = Vector3(impact.x, impact.y, impact.z)
		var on: bool = not is_inf(impact.w) and hit.distance_to(at) < 9.0 and run.view().bombs(id) > 0
		var away: bool = ground_m(p, at) < 500.0 and vel.dot(at - p) < 0.0
		var goal: Vector3 = at + up_t * 90.0
		if away:
			goal = p + vel.normalized() * 400.0 + p.normalized() * 30.0      # run out before turning back
		var press: int = PilotInput.FIRE2 if on and not released else 0
		released = on
		steer(goal, 75.0, false, press)
	return false


## One tick of the possessed tower: slews at the lead point of `target` and fires when on it.
func turret_tick(target: int, weapon: StringName, range_m: float, hit_m: float = 14.0) -> void:
	var id: int = run.possessed()
	if id == MissionRun.NONE or not run.view().alive(target):
		run.tick()
		return
	var v: SimView = run.view()
	var p: Vector3 = v.pos(id)
	var tp: Vector3 = v.pos(target)
	var aim: Vector3 = AimSolver.aim_dir(p, Vector3.ZERO, tp, v.vel(target), _muzzle(weapon))
	var inp: PilotInput = PilotInput.new()
	if aim != Vector3.ZERO:
		var local: Vector3 = v.basis(id).inverse() * aim
		var yaw: float = atan2(-local.x, -local.z)
		var pitch: float = atan2(local.y, Vector2(local.x, local.z).length())
		inp.yaw = clampf(yaw * 8.0, -1.0, 1.0)
		inp.pitch = clampf(pitch * 8.0, -1.0, 1.0)
		if absf(yaw) + absf(pitch) < atan2(hit_m, p.distance_to(tp)) and p.distance_to(tp) < range_m:
			inp.buttons = PilotInput.FIRE1
	run.tick(inp)


func _flight(def_id: int) -> FlightGains:
	if not _gains.has(def_id):
		var def: ShipDef = _ship(def_id)
		_gains[def_id] = BridgeParams.from_autopilot(BridgeParams.autopilot_raw(run.content, def.autopilot), def,
				run.content.rules, run.content.rules.tick_hz, run.content.flight_common).gains
	return _gains[def_id]


func _ship(def_id: int) -> ShipDef:
	for s: ShipDef in run.content.ships:
		if run.def_id(s.id) == def_id:
			return s
	return null


func _muzzle(weapon: StringName) -> float:
	for wp: WeaponDef in run.content.weapons:
		if wp.id == weapon:
			return _projectile(wp.projectile).speed_mps
	return 1.0


func _projectile(name: StringName) -> ProjectileDef:
	for pd: ProjectileDef in run.content.projectiles:
		if pd.id == name:
			return pd
	return null
