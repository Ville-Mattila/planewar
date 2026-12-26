class_name BomberBrain extends DartBrain
## The Bomber autopilot (05 s6.4, AI-14) on the DartBrain pipeline (think: docked check, one probe, PULL_UP with the
## A-92 exit, the RTB rule, dispatch, shaping; act: the A-89 check, the mode's controller, the AttackRun sight).
## AUTO = DOCKED (01 s4.3): docked it stays DOCKED; airborne with no order the RTB rule asks for one system RETURN
## (FLAG_PREPEND) and the landing pilot takes it to the best pad, or LOITERs (the DB9 hold orbit, AI-56) over home at
## `no_pad_loiter_altitude_m`, re-trying the pad choice every `no_pad_retry_s` while no pad is free. Orders: ATTACK
## (AttackRun, level release: `dart_dive` off), MOVE, RETURN, HOLD; PATROL / GUARD fly their legs and orbits without a
## choice point (it never dogfights: `DartModes.engages` off). An ATTACK on a ship is not a bomber's job: it fails at once
## (INVALID_TARGET). After any ATTACK completes or fails: RETURN (`AttackHead.return_after`), in the same think. Under attack
## before R2 the run aborts to egress (`AttackRun.abort_on_hit`); once R2 has begun it continues (05 s6.3's hull abort still
## applies); an aborted run and one that left the target standing with bombs aboard go home with the order standing.
## Gunless: the RTB rule has no ammo term; egress flips on an inbound rocket (AttackRun R4). Released mid-run, the run
## re-plans (05 s2.5, `AttackRun.resume`): no bombs -> DONE -> RETURN; within `ip_dist_m` and `continue_deg` of the nose
## -> RUN_IN from there; otherwise a new IP.


## The Bomber brain from content (`ap` = ap_bomber's dictionary); null when a required block is missing.
static func create(c: ContentSet, ap: Dictionary, def: ShipDef, t: Terrain, ring2_m: float = INF) -> BomberBrain:
	var b: BomberBrain = BomberBrain.new()
	if not DartBrain.fill(b, c, ap, def, t, ring2_m, false, false) or not b.prm.has_bombs:
		return null
	b.modes.engages = false
	b.modes.run.dart_dive = false
	b.modes.run.abort_on_hit = true
	b.modes.attack.return_after = true
	return b


## 05 s6.4: AUTO is DOCKED, so an airborne Bomber without an order (order_tick -1) asks for RETURN like the RTB rule.
func _needs_rtb(id: int, s: int, view: SimView, st: AiState, tick: int) -> bool:
	return st.order_tick[s] == -1 or super._needs_rtb(id, s, view, st, tick)


func _docked_needs_order() -> bool:
	return true
