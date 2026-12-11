extends GdUnitTestSuite
## AI-27 CI-sized scenario (05 s7.6; the 20-minute 4-bot acceptance soak is test/soak/test_ai27_military_soak.gd): two
## bots built the shipped way (`AiSession.make`) on cradle slots 0 and 2 (vanguard, bulwark; Hard cadence, seed 27).
## Each bot launches a raid within 10 minutes; at launch every member flies the bot's MOVE to the squad's rally point in
## the Deck band (FLAG_LOW, issuer = the bot's slot) or a RETURN to refuel first; the first raid leaves FORM (INGRESS
## or later) within 3 minutes of its launch. A siege launches from MatchArc EXPAND on (within 12 minutes) in the
## AIR_LOW band with at least `siege_min_members`, its members on the bot's MOVE (no FLAG_LOW) or refuelling first.
## timing: runaway guards only (R0 B.17 A-97)

const SLOTS: PackedInt32Array = [0, 2]
const LAUNCH_S: int = 600
const FORM_S: int = 180
const SIEGE_S: int = 720


func test_each_bot_launches_a_raid_that_leaves_form() -> void:
	var docs: Array[StringName] = [&"vanguard", &"bulwark"]
	var w: SimWorld = Ai27Kit.world(27, SLOTS, docs)
	var d: AiDriver = Ai27Kit.driver(w, SLOTS, SLOTS.size())
	var mm: MilitaryManager = Ai27Kit.military(d)
	var first: Squad = null
	var seen: Array[Squad] = [null, null]
	var done: PackedByteArray = PackedByteArray([0, 0])
	var t: int = 0
	while t < LAUNCH_S and (done[0] == 0 or done[1] == 0):
		var _h: int = Ai27Kit.run(w, Ai27Kit.HZ)
		t += 1
		for k: int in SLOTS.size():
			for q: Squad in mm.squads_of(SLOTS[k]):
				if q.kind == Squad.Kind.RAID and seen[k] == null:
					seen[k] = q
					first = q if first == null else first
			if seen[k] != null and done[k] == 0 and seen[k].state == Squad.State.FORM and seen[k].issued 					and w.tick() > seen[k].since + 1:       # the orders apply on the tick after the think
				_assert_launch_orders(w, seen[k])
				done[k] = 1
	assert_int(mm.st_raids[0]).override_failure_message("slot 0 launched no raid in %d s" % LAUNCH_S).is_greater_equal(1)
	assert_int(mm.st_raids[2]).override_failure_message("slot 2 launched no raid in %d s" % LAUNCH_S).is_greater_equal(1)
	var since: int = first.launched
	while w.tick() - since < FORM_S * Ai27Kit.HZ and first.state == Squad.State.FORM:
		var _h2: int = Ai27Kit.run(w, Ai27Kit.HZ)
	assert_int(first.state).override_failure_message("the first raid never left FORM").is_not_equal(Squad.State.FORM)


func test_a_bot_launches_a_siege_from_expand_on() -> void:
	var w: SimWorld = Ai27Kit.world(27, SLOTS, [&"vanguard", &"bulwark"])
	var d: AiDriver = Ai27Kit.driver(w, SLOTS, SLOTS.size())
	var mm: MilitaryManager = Ai27Kit.military(d)
	var q: Squad = null
	var t: int = 0
	while t < SIEGE_S and q == null:
		var _h: int = Ai27Kit.run(w, Ai27Kit.HZ)
		t += 1
		for slot: int in SLOTS:
			for s: Squad in mm.squads_of(slot):
				if s.kind == Squad.Kind.SIEGE:
					q = s
					assert_int(w.view().match_arc()).is_greater_equal(MatchArc.Arc.EXPAND)
	assert_object(q).override_failure_message("no siege in %d s" % SIEGE_S).is_not_null()
	assert_int(q.band).is_equal(ThreatMap.AIR_LOW)
	assert_int(q.members.size()).is_greater_equal(mm.prm.siege_min)
	while not q.issued or w.tick() <= q.since + 1:
		var _h2: int = Ai27Kit.run(w, Ai27Kit.HZ)
	for id: int in q.members:                    # no Deck band; a member short of fuel refuels first
		var h: OrderSpec = w.view().order_head(id)
		assert_object(h).is_not_null()
		assert_int(h.issuer).is_equal(q.slot)
		assert_bool(h.kind == OrderSpec.Kind.RETURN or (h.kind == OrderSpec.Kind.MOVE and (h.flags & OrderSpec.FLAG_LOW) == 0)).is_true()


# Members right after the launch think: the bot's MOVE to the rally point (FLAG_LOW) or a refuelling RETURN.
func _assert_launch_orders(w: SimWorld, q: Squad) -> void:
	assert_int(q.members.size()).is_greater_equal(1)
	for id: int in q.members:
		var h: OrderSpec = w.view().order_head(id)
		assert_object(h).is_not_null()
		assert_int(h.issuer).is_equal(q.slot)
		if h.kind == OrderSpec.Kind.MOVE:
			assert_vector(h.point).is_equal_approx(q.rally, Vector3(0.5, 0.5, 0.5))
			assert_int(h.flags & OrderSpec.FLAG_LOW).is_equal(OrderSpec.FLAG_LOW)
		else:
			assert_int(h.kind).is_equal(OrderSpec.Kind.RETURN)
