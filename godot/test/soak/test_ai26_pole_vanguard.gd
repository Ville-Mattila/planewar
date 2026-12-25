extends GdUnitTestSuite
## AI-26 soak layer (not a CI gdUnit shard: the sim-ai-b shard has a 15 min limit; nightly job `soak-gdunit`): the slow books of
## test/sim/ai/test_ai26_pole.gd. A solo Normal bot on vanguard_standard (and, TA-34, bulwark_standard) waits for a fuelled unit (`pole_fuel01`) and places
## the pole Outpost (the `relay_station` node) by 18:00 (measured 17:42), not before `pole_after_s` (540 s), within 1,500 m
## of the pole. timing: runaway guards only (R0 B.17 A-97)

const HZ: int = 30
const RUN_S: int = 1080                                                         # 18:00 (lands at 17:42)
const TIER: int = 1


func test_vanguard_standard_places_the_pole_outpost_by_eighteen_minutes() -> void:
	_places_the_pole_outpost(&"vanguard_standard")


func test_bulwark_standard_places_the_pole_outpost_by_eighteen_minutes() -> void:
	_places_the_pole_outpost(&"bulwark_standard")


func _places_the_pole_outpost(book_id: StringName) -> void:
	var found: bool = false
	for book: OpeningBook in Ai23Kit.shipped_books():
		if book.id != book_id:
			continue
		found = true
		var w: SimWorld = Ai27Kit.world(26, PackedInt32Array([0]), [book.doctrine])
		var d: AiDriver = Ai27Kit.driver(w, PackedInt32Array([0]), 1, TIER)
		var cb: CommanderBrain = Ai27Kit.commander(d)
		var only: Array[OpeningBook] = [book]
		cb.set_books(only)
		var e: EconomyManager = cb.economy
		var sites: MapSites = Ai23Kit.sites()
		var at: int = -1
		for s: int in RUN_S:
			var _h: int = Ai27Kit.run(w, HZ)
			if at < 0 and e.expansion.st_pole[0] > 0:
				at = s + 1
		var pole: Vector3 = sites.pole(sites.slot_dir(0))
		var near: float = _outpost_gap_m(w, pole)
		prints("AI-26 pole:", book.id, "job placed at", at, "s; Outpost", near, "m from the pole; started", e.expansion.st_started[0], "placed", e.expansion.st_placed[0], "pole", e.expansion.st_pole[0], "used", e.expansion.used(0))
		assert_int(at).override_failure_message("%s: no pole Outpost by %d s" % [book.id, RUN_S]).is_greater(0)
		assert_int(at).override_failure_message("%s: before pole_after_s" % book.id).is_greater_equal(roundi(e.prm.pole_after_ticks / HZ))
		assert_float(near).override_failure_message("%s: the pole Outpost stands %.0f m from the pole" % [book.id, near]).is_less(1500.0)
	assert_bool(found).override_failure_message("no shipped book %s" % book_id).is_true()


# The distance (m) from `pole` to the nearest own Outpost (INF without one).
func _outpost_gap_m(w: SimWorld, pole: Vector3) -> float:
	var best: float = INF
	var op: int = int(Ai16Kit.content().entity_index[&"outpost"])
	for s: int in w.store().structures:
		if w.store().owner[s] == 0 and w.store().def_id[s] == op:
			best = minf(best, w.store().pos[s].normalized().angle_to(pole) * Sphere.PLANET_RADIUS)
	return best
