class_name MissionPlays extends RefCounted
## GD-30: the 02 s16.2 beats of M1-M3 as the scripted player plays them (commands and `PilotInput` only), in the table's
## order. `play` returns "" when the mission is won, else the beat that did not happen. Every beat copes with a ship lost
## on the way: the replacement is taken and the beat goes on.

const NONE: int = MissionRun.NONE
const LIMIT_S: float = 1200.0               ## a mission not won by then is given up: the run is not winning

var r: MissionRun
var pl: MissionPilot
var _target: int = NONE
var turret_at_s: float = 0.0               ## M3: the player takes the Autocannon no sooner than this


func _init(mission_run: MissionRun) -> void:
	r = mission_run
	pl = MissionPilot.new(mission_run)


func play(mission_id: String) -> String:
	var failed: String = _m1() if mission_id == "m01_landfall" else (_m2() if mission_id == "m02_two_kill_speeds" else _m3())
	if failed == "" and r.rt.result() != MissionRuntime.Result.WON:
		r.idle(2.0)
		failed = "" if r.rt.result() == MissionRuntime.Result.WON else "not won"
	return failed


func _m1() -> String:
	pl.beat(&"take_off")
	if not pl.take_off() or not r.done(&"o_take_off"):
		return "take off"
	pl.beat(&"rings")
	var tags: Array[StringName] = [&"ring_1", &"ring_2", &"ring_3"]
	for _i: int in 150 * MissionRun.HZ:
		if r.done(&"o_rings"):
			break
		pl.steer(r.sp.features()[tags[mini(r.objective(&"o_rings").index, 2)]], 90.0)
	if not r.done(&"o_rings"):
		return "rings"
	pl.beat(&"uplink")
	for _i: int in 3:
		if not r.done(&"o_uplink"):
			var _c: bool = pl.to_altitude(1520.0) and pl.to_altitude(1150.0)
	if not r.done(&"o_uplink"):
		return "uplink"
	pl.beat(&"release")
	if not _release_and_return():
		return "release in the dive"
	pl.beat(&"dock")
	if not _land(&"o_dock"):
		return "dock"
	pl.wait_service()
	pl.beat(&"recover")
	for _i: int in 3:
		if not r.done(&"o_release") and r.possessed() != NONE:
			var _r: int = r.command(Command.release(r.slot))
			r.idle(2.0)
	if not r.done(&"o_release"):
		return "second release"
	r.rt.on_camera_tier(&"commander")
	r.tick()
	return ""


# Lets go in flight, watches the autopilot, takes the Dart again.
func _release_and_return() -> bool:
	var id: int = r.possessed()
	if id == NONE or r.command(Command.release(r.slot)) != CommandResult.Code.ACCEPTED:
		return false
	r.idle(4.0 + r.pause_s)
	if not r.view().alive(id):
		return false
	var taken: bool = r.command(Command.possess(r.slot, id)) == CommandResult.Code.ACCEPTED
	r.tick()
	return taken


# A landing of the player's own: a ship that is already sitting there (a replacement) goes up first.
func _land(oid: StringName) -> bool:
	for _i: int in 3:
		if r.done(oid):
			break
		var id: int = r.possessed()
		if id != NONE and r.view().dock_state(id) != 0:
			var _t: bool = pl.take_off(120.0)
		var _d: bool = pl.dock(r.tagged(&"home_core"))
		r.tick()
	return r.done(oid)


func _m2() -> String:
	pl.beat(&"take_off")
	if not pl.take_off(120.0):
		return "take off"
	pl.beat(&"drones")
	if not _hunt(&"o_drones", 2):
		return "drones"
	pl.beat(&"beacons")
	if not _beacons():
		return "beacons"
	pl.beat(&"rearm")
	if not _land(&"o_rearm"):
		return "rearm"
	pl.wait_service()
	var _t: bool = pl.take_off(120.0)
	pl.beat(&"defend")
	return "" if _hunt(&"o_intercept", 4) else "intercept"


func _beacons() -> bool:
	while r.seconds() < LIMIT_S:
		if r.done(&"o_beacons") or not r.running():
			break
		var before: int = r.w.tick()
		_beacon_pass()
		if r.w.tick() == before:
			r.idle(1.0)          # nothing to fly yet (a replacement or the service is on its way)
	return r.done(&"o_beacons")


# One bombing run on the nearest beacon, or the trip home for more bombs.
func _beacon_pass() -> void:
	var id: int = r.possessed()
	if id == NONE:
		return
	if r.view().bombs(id) == 0:
		var _d: bool = pl.dock(r.tagged(&"home_core"))
		pl.wait_service()
		return
	var t: int = _nearest(&"relay_pylon", 2)
	if t != NONE:
		var _b: bool = pl.bomb(t)
		pl.loiter(r.view().pos(id) if r.view().alive(id) else Vector3.ZERO, 1.0)


# Guns down the living Darts of `owner`, nearest first, until the objective is done; with none in the sky, waits above
# the base.
func _hunt(oid: StringName, owner: int) -> bool:
	while r.seconds() < LIMIT_S:
		if r.done(oid) or not r.running():
			break
		var t: int = _nearest(&"dart", owner)
		if t != NONE:
			var before: int = r.w.tick()
			_notice(t)
			var _k: bool = pl.gun_down(t, 90.0)
			if r.w.tick() == before:
				r.idle(1.0)          # no ship to fly yet: the replacement is on its way
		else:
			pl.loiter(pl.world_point(r.view().pos(r.tagged(&"home_core")), 250.0), 1.0)
	return r.done(oid)


func _nearest(def: StringName, owner: int) -> int:
	var me: int = r.possessed()
	var best: int = NONE
	var best_d: float = INF
	for id: int in r.units(def, owner):
		var d: float = 0.0 if me == NONE else r.view().pos(me).distance_to(r.view().pos(id))
		if d < best_d:
			best = id
			best_d = d
	return best


## M3 up to the raiders: release, build, queue, then the three kills from the Autocannon.
func raid() -> String:
	r.idle(2.0)
	r.auto_possess = false
	pl.beat(&"release")
	if r.command(Command.release(r.slot)) != CommandResult.Code.ACCEPTED:
		return "release"
	r.idle(1.0)
	if not r.done(&"o_release"):
		return "release"
	pl.beat(&"build")
	if not _build(&"solar_array", 270.0, 200.0) or not _build(&"autocannon_turret", 90.0, 500.0):
		return "place"
	var bay: int = r.units(&"vehicle_bay", r.slot)[0]
	if r.command(Command.produce(r.slot, bay, r.def_id(&"harvester"), 1)) != CommandResult.Code.ACCEPTED:
		return "queue"
	for _i: int in 90 * MissionRun.HZ:
		if r.done(&"o_solar") and r.done(&"o_turret"):
			break
		r.tick()
	pl.beat(&"raiders")
	while r.seconds() < turret_at_s and r.running():
		r.tick()
	if r.units(&"autocannon_turret", r.slot).is_empty() or not _possess(r.units(&"autocannon_turret", r.slot)[0]):
		return "possess the turret"
	if not _from_tower(&"o_raiders", &"gun_turret", 700.0, 14.0, &"dart", PackedInt32Array([2])):
		return "raiders"
	_let_go()
	return ""


func _m3() -> String:
	var failed: String = raid()
	if failed != "":
		return failed
	pl.beat(&"bomber")
	if not _hunt_bomber(&"o_bomber_1"):
		return "bomber 1"
	_let_go()
	pl.beat(&"escort")
	for _i: int in 60:
		if r.units(&"dart", r.slot).size() >= 2:
			break
		r.idle(1.0)
	var harvesters: PackedInt32Array = r.units(&"harvester", r.slot)
	var darts: PackedInt32Array = r.units(&"dart", r.slot)
	if harvesters.is_empty() or darts.size() < 2:
		return "nothing to escort"
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.ESCORT, harvesters[0])
	if r.command(Command.order(r.slot, darts.slice(0, 2), spec)) != CommandResult.Code.ACCEPTED:
		return "escort order"
	r.idle(3.0)
	if not r.done(&"o_escort"):
		return "escort"
	pl.beat(&"flak")
	if r.tagged(&"flak") == NONE or not _possess(r.tagged(&"flak")):
		return "possess the flak"
	if not _from_tower(&"o_bomber_2", &"flak_gun", 1450.0, 20.0, &"bomber", PackedInt32Array([6, 4])):
		return "bomber 2"
	r.tick()
	return ""


# Shoots from the possessed tower at the nearest of `owners`' `def` until the objective is done or the tower is gone.
func _from_tower(oid: StringName, weapon: StringName, range_m: float, hit_m: float, def: StringName, owners: PackedInt32Array) -> bool:
	for _i: int in roundi(LIMIT_S) * MissionRun.HZ:
		var tower: int = r.possessed()
		if r.done(oid) or not r.running() or tower == NONE or r.seconds() >= turret_at_s + LIMIT_S:
			break
		var near: int = NONE
		var near_d: float = INF
		for owner: int in owners:
			for id: int in r.units(def, owner):
				var d: float = r.view().pos(tower).distance_to(r.view().pos(id))
				if d < near_d:
					near = id
					near_d = d
		pl.turret_tick(near, weapon, range_m, hit_m)
	return r.done(oid)


# Takes a Dart and guns down the Bombers until `oid` is done.
func _hunt_bomber(oid: StringName) -> bool:
	while r.seconds() < LIMIT_S:
		if r.done(oid) or not r.running():
			break
		var me: int = r.possessed()
		if me == NONE or r.view().def_id(me) != r.def_id(&"dart") or r.view().fuel01(me) < 0.05:
			var fresh: int = _fuelled_dart()
			if fresh == NONE or not _possess(fresh):
				r.idle(1.0)
				continue
			pl.beat(&"hunt")
		var t: int = _nearest(&"bomber", 4)
		if t == NONE:
			t = _nearest(&"bomber", 6)
		if t == NONE:
			pl.loiter(pl.world_point(r.view().pos(r.units(&"core", r.slot)[0]), 250.0), 1.0)
		else:
			var before: int = r.w.tick()
			var _k: bool = pl.gun_down(t, 20.0)
			if r.w.tick() == before:
				r.idle(1.0)
	return r.done(oid)


# A slow player needs a moment to pick up each new target.
func _notice(target: int) -> void:
	if r.pause_s > 0.0 and target != _target:
		_target = target
		pl.loiter(r.view().pos(target), 1.5)


# The player's Dart with the fullest tank; one that ran dry is left where it is (a player takes another).
func _fuelled_dart() -> int:
	var best: int = NONE
	for id: int in r.units(&"dart", r.slot):
		if r.view().fuel01(id) >= 0.05 and (best == NONE or r.view().fuel01(id) > r.view().fuel01(best)):
			best = id
	return best


func _let_go() -> void:
	if r.possessed() != NONE:
		var _r: int = r.command(Command.release(r.slot))
		r.tick()


func _possess(id: int) -> bool:
	_let_go()
	var code: int = r.command(Command.possess(r.slot, id))
	r.tick()
	return code == CommandResult.Code.ACCEPTED


# Builds `def` on the first free site going round the Core; false when none takes it.
func _build(def: StringName, bearing_deg: float, dist_m: float) -> bool:
	var core: Vector3 = r.view().pos(r.units(&"core", r.slot)[0]).normalized()
	for k: int in 24:
		var at: Vector3 = MissionPlaces.offset(core, bearing_deg + 15.0 * float(k), dist_m)
		if r.command(Command.build(r.slot, r.def_id(def), Sphere.cell_of(at, Sphere.GRID_BUILD), 0)) == CommandResult.Code.ACCEPTED:
			return true
	return false
