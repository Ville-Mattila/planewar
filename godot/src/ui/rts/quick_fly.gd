class_name QuickFly extends RefCounted
## Quick Fly (docs/06 s7.6, P1): possess the best own-team ship no human flies.
## score = serviced_bonus * docked_and_serviced + class_pref - distance_to_focus / dist_div; needs fuel >= 50 % and ammo > 0.
## Numbers (bonus, class prefs per ship def id, floors) from rts.json `quick_fly_*`. Pure over SimView reads.


## Score of one ship, or -INF when it is not eligible.
static func score(v: SimView, id: int, team: int, focus: Vector3) -> float:
	if not v.alive(id) or v.team(id) != team or v.possessor(id) >= 0:
		return -INF
	if v.fuel01(id) < RtsParams.param("quick_fly_fuel_min01") or v.ammo(id) <= 0:
		return -INF
	var sd: ShipDef = ContentDB.ship(v.def_id(id))
	if sd == null:
		return -INF
	var key: String = "quick_fly_pref_%s" % sd.id
	if not RtsParams.has(key):
		return -INF
	var s: float = RtsParams.param(key) - v.pos(id).distance_to(focus) / RtsParams.param("quick_fly_dist_div")
	if serviced(v, id):
		s += RtsParams.param("quick_fly_serviced_bonus")
	return s


static func serviced(v: SimView, id: int) -> bool:
	if v.dock_state(id) != 2:
		return false
	var p: Vector3 = v.service_progress(id)
	return minf(p.x, minf(p.y, p.z)) >= RtsParams.param("quick_fly_serviced_min01")


## Best ship id of `team`; -1 when none is eligible. Ties go to the lower id.
static func pick(v: SimView, team: int, focus: Vector3) -> int:
	var best: int = -1
	var best_s: float = -INF
	for id: int in v.ships():
		var s: float = score(v, id, team, focus)
		if s > best_s:
			best_s = s
			best = id
	return best


## POSSESS of the best ship, or null when there is none (the host toasts the locale key `ui.quickfly.none`).
static func command(v: SimView, player: int, team: int, focus: Vector3) -> Command:
	var id: int = pick(v, team, focus)
	return Command.possess(player, id) if id >= 0 else null
