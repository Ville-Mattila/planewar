extends GdUnitTestSuite
## AI-26 acceptance (05 s7.7, s13 AI-26): "roster deficits close within 2 min when affordable; caps respected". A Normal bot
## (shipped driver, `AiSession.make`, cradle slot 0, vanguard_standard) plays the opening book; at 5:30, past the
## hand-over, its stockpile is topped up and its Normal roster is set to its own counts plus a deficit (2 Darts, a Lancer, a
## Scout: 80 s of one Shipyard). Pass: every deficit is closed 120 s later; with a unit cap at the current count + 2 the
## roster never passes the cap and the manager rests (REJECTED_CAP). The shipped `muster` is empty: the military manager
## queues nothing (`st_musters` stays 0) while the production manager does. timing: runaway guards only (R0 B.17 A-97)

const HZ: int = 30
const TIER: int = 1
const START_S: int = 330
const CLOSE_S: int = 120
const SLOTS: PackedInt32Array = [0]


func _world(caps_units: int = 0) -> SimWorld:
	return Ai27Kit.world(26, SLOTS, [&"vanguard"], &"skirmish", PackedInt32Array(), false, caps_units)


func _driver(w: SimWorld) -> AiDriver:
	var d: AiDriver = Ai27Kit.driver(w, SLOTS, 1, TIER)
	var cb: CommanderBrain = Ai27Kit.commander(d)
	var only: Array[OpeningBook] = []
	for b: OpeningBook in Ai23Kit.shipped_books():
		if b.id == &"vanguard_standard":
			only.append(b)
	cb.set_books(only)
	return d


func _def(id: StringName) -> int:
	return int(Ai16Kit.content().entity_index[id])


func test_roster_deficits_close_within_two_minutes() -> void:
	var w: SimWorld = _world()
	var d: AiDriver = _driver(w)
	var pm: ProductionManager = Ai26Kit.production(d)
	var _h: int = Ai27Kit.run(w, START_S * Ai27Kit.HZ)
	w.economy().economy.credit(0, 3000, 0)
	var want: Dictionary = {}
	for id: StringName in [&"dart", &"lancer", &"scout"]:
		want[_def(id)] = Ai26Kit.have(w, 0, _def(id)) + (2 if id == &"dart" else 1)
	Ai26Kit.set_roster(pm, TIER, want)
	var closed: int = -1
	for s: int in CLOSE_S:
		var _h2: int = Ai27Kit.run(w, HZ)
		if closed < 0 and _met(w, want):
			closed = s + 1
	prints("AI-26 roster: deficits (2 dart, 1 lancer, 1 scout) closed after", closed, "s; queued", pm.st_queued[0])
	assert_int(closed).override_failure_message("deficits not closed in %d s" % CLOSE_S).is_greater(0)
	assert_int(pm.st_queued[0]).is_equal(4)


func test_the_unit_cap_is_respected() -> void:
	var probe: SimWorld = _world()                                                # the same seed, uncapped: the count at 5:30
	var _dp: AiDriver = _driver(probe)
	var _hp: int = Ai27Kit.run(probe, START_S * Ai27Kit.HZ)
	var cap: int = Ai26Kit.units(probe, 0) + 2
	var w: SimWorld = _world(cap)
	var d: AiDriver = _driver(w)
	var pm: ProductionManager = Ai26Kit.production(d)
	var _h: int = Ai27Kit.run(w, START_S * Ai27Kit.HZ)
	assert_int(Ai26Kit.units(w, 0)).is_less_equal(cap)
	w.economy().economy.credit(0, 3000, 0)
	Ai26Kit.set_roster(pm, TIER, {_def(&"dart"): 40})
	var peak: int = 0
	for _s: int in 200:
		var _h2: int = Ai27Kit.run(w, HZ)
		peak = maxi(peak, Ai26Kit.units(w, 0))
	prints("AI-26 caps: cap", cap, "peak units", peak, "cap rests", pm.st_cap_rests[0], "queued", pm.st_queued[0])
	assert_int(peak).is_less_equal(cap)
	assert_int(peak).override_failure_message("the roster should fill to the cap").is_equal(cap)
	assert_int(pm.st_cap_rests[0]).is_greater(0)


func test_the_shipped_muster_is_empty_and_the_roster_produces() -> void:
	var w: SimWorld = _world()
	var d: AiDriver = _driver(w)
	var _h: int = Ai27Kit.run(w, 480 * Ai27Kit.HZ)
	var cb: CommanderBrain = Ai27Kit.commander(d)
	prints("AI-26 muster: musters", cb.military.st_musters[0], "roster PRODUCE", cb.economy.production.st_queued[0])
	assert_int(cb.military.st_musters[0]).is_equal(0)
	assert_int(cb.economy.production.st_queued[0]).is_greater(0)


func _met(w: SimWorld, want: Dictionary) -> bool:
	for k: Variant in want.keys():
		if Ai26Kit.have(w, 0, int(k)) < int(want[k]):
			return false
	return true
