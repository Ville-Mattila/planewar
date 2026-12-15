extends GdUnitTestSuite
## AI-27 scripted ambush (05 s7.6 ABORT, 05 s13 AI-27 acceptance): two bots built the shipped way on cradle slots 0
## and 2 (seed 27, AI seed `AI_SEED`, Hard cadence, DEBUG_SPAWN allowed). Once a raid flies INGRESS, enemy flak
## batteries and autocannon turrets are spawned on its route ahead of the leader, inside its team's sight. The route
## risk then rises above `abort_risk_mult` x the plan (+ `abort_risk_floor_dps`; or the losses pass `abort_loss_frac`):
## the squad aborts (EGRESS, `aborted`, the bot's abort counter), and its members fly the bot's MOVE back to the rally
## point (or already its RETURN home: an abort near the rally point ends EGRESS on the next think). A control run
## without the ambush keeps the same squad from aborting over the same span.
## timing: runaway guards only (R0 B.17 A-97)

const SLOTS: PackedInt32Array = [0, 2]
const FIND_S: int = 720
const REACT_S: int = 8
const AHEAD_M: float = 900.0
## The driver's AI RNG seed (book draws). AI-25: with the reactive economy, seed 5's first raid sights the target base's
## undiscovered towers 3 s into INGRESS and aborts on its own (route risk 540 -> 742 DPS), which voids the control run;
## seed 6's first raid has no such discovery in the window (seeds 8 and 9 hold too; 11 sights; 7 has no raid by 12:00).
const AI_SEED: int = 6
const AMBUSH: Array[StringName] = [&"flak_battery", &"autocannon_turret", &"flak_battery", &"autocannon_turret",
		&"flak_battery", &"autocannon_turret", &"flak_battery", &"autocannon_turret"]


func test_an_ambush_on_the_route_aborts_the_raid() -> void:
	var w: SimWorld = Ai27Kit.world(27, SLOTS, [&"vanguard", &"bulwark"], &"skirmish", PackedInt32Array(), true)
	var d: AiDriver = Ai27Kit.driver(w, SLOTS, SLOTS.size(), 2, AI_SEED)
	var mm: MilitaryManager = Ai27Kit.military(d)
	var q: Squad = _first_ingress(w, mm)
	assert_object(q).override_failure_message("no raid reached INGRESS in %d s" % FIND_S).is_not_null()
	var aborts0: int = mm.st_aborts[q.slot]
	_ambush(w, q)
	var t: int = 0
	while t < REACT_S and not q.aborted:
		var _h: int = Ai27Kit.run(w, Ai27Kit.HZ)
		t += 1
	assert_bool(q.aborted).override_failure_message("no abort within %d s of the ambush" % REACT_S).is_true()
	assert_int(q.state).is_equal(Squad.State.EGRESS)
	assert_int(mm.st_aborts[q.slot]).is_equal(aborts0 + 1)
	var _h2: int = Ai27Kit.run(w, 2 * Ai27Kit.HZ)          # the EGRESS orders go out and apply
	var back: int = 0
	for id: int in q.members:
		var h: OrderSpec = w.view().order_head(id)
		var to_rally: bool = h != null and h.kind == OrderSpec.Kind.MOVE and h.point.is_equal_approx(q.rally)
		if h != null and h.issuer == q.slot and (to_rally or h.kind == OrderSpec.Kind.RETURN):
			back += 1                                         # EGRESS: the rally point, then home once the leader is there
	assert_int(back).override_failure_message("members flying back (rally point or home): %d of %d" % [back, q.members.size()]).is_equal(q.members.size())


func test_without_the_ambush_the_same_raid_flies_on() -> void:
	var w: SimWorld = Ai27Kit.world(27, SLOTS, [&"vanguard", &"bulwark"], &"skirmish", PackedInt32Array(), true)
	var d: AiDriver = Ai27Kit.driver(w, SLOTS, SLOTS.size(), 2, AI_SEED)
	var mm: MilitaryManager = Ai27Kit.military(d)
	var q: Squad = _first_ingress(w, mm)
	assert_object(q).is_not_null()
	var _h: int = Ai27Kit.run(w, REACT_S * Ai27Kit.HZ)
	assert_bool(q.aborted).is_false()


# Steps until some raid squad flies INGRESS with a leader (one think after the state change: its orders went out).
func _first_ingress(w: SimWorld, mm: MilitaryManager) -> Squad:
	for _t: int in FIND_S:
		var _h: int = Ai27Kit.run(w, Ai27Kit.HZ)
		for slot: int in SLOTS:
			for q: Squad in mm.squads_of(slot):
				if q.kind == Squad.Kind.RAID and q.state == Squad.State.INGRESS and q.issued and q.leader != 0:
					return q
	return null


# Four flak batteries and four autocannon turrets of the other bot, `AHEAD_M` ahead of the leader on its line to the
# target, spread 100 m apart across it. (AI-25: with the reactive economy the first raid can plan against a defended
# base, route risk ~410 DPS; four towers added ~180 DPS, under 1.5 x the plan + the floor. Eight keep the ambush decisive.)
func _ambush(w: SimWorld, q: Squad) -> void:
	var enemy: int = SLOTS[1] if q.slot == SLOTS[0] else SLOTS[0]
	var team: int = w.view().player_state(enemy).team
	var lp: Vector3 = w.view().pos(q.leader).normalized()
	var tp: Vector3 = q.target_pos.normalized()
	var ahead: Vector3 = Sphere.slerp_dir(lp, tp, minf(AHEAD_M / (lp.angle_to(tp) * Sphere.PLANET_RADIUS), 1.0))
	var side: Vector3 = ahead.cross(tp - lp).normalized()
	var c: ContentSet = Ai27Kit.content()
	var k: int = 0
	for def: StringName in AMBUSH:
		var dir: Vector3 = (ahead + side * ((float(k) - 3.5) * 100.0 / Sphere.PLANET_RADIUS)).normalized()
		var p: Vector3 = dir * (Sphere.PLANET_RADIUS + w.terrain().height_at(dir))
		var cmd: Command = CommandPayload.debug_spawn(enemy, int(c.entity_index[def]), enemy, team, p, Vector3.ZERO,
				Sphere.tangent_frame(dir).y)
		assert_int(w.apply_command(cmd).code).is_equal(CommandResult.Code.ACCEPTED)
		k += 1
