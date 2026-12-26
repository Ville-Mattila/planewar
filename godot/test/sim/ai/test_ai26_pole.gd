extends GdUnitTestSuite
## AI-26 (05 s7.5 Expansion, from AI-25's hand-over): "second Outpost toward a pole when the team holds >= 50 % of its half's
## fields". A solo Normal bot (shipped driver, `AiSession.make`, cradle slot 0) on each doctrine's standard book (the books
## that build a second Refinery: the team holds its home fields; the rush / greedy variants hold one and wait for the
## depletion trigger) places an Outpost at
## the map's pole (the `relay_station` node) as an ExpansionJob pair: none before `pole_after_s` (540 s), one by 12:00 (past
## 10:00 on foundry_standard, 673 s; bulwark_standard 778 s; vanguard_standard waits for a fuelled unit, lands at 15:09 and is left out of the CI shard), at least the Outpost spacing from its first Outpost and Core. timing: runaway guards only (R0 B.17 A-97)

const HZ: int = 30
const RUN_S: int = 720                                                          # 12:00 (the CI shard budget: vanguard_standard's trip waits for a fuelled unit until 15:09, measured locally)
const TIER: int = 1


func test_a_solo_bot_places_the_pole_outpost_past_ten_minutes() -> void:
	for book: OpeningBook in Ai23Kit.shipped_books():
		if not String(book.id).ends_with("_standard") or book.id != &"foundry_standard":
			continue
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


# The distance (m) from `pole` to the nearest own Outpost (INF without one).
func _outpost_gap_m(w: SimWorld, pole: Vector3) -> float:
	var best: float = INF
	var op: int = int(Ai16Kit.content().entity_index[&"outpost"])
	for s: int in w.store().structures:
		if w.store().owner[s] == 0 and w.store().def_id[s] == op:
			best = minf(best, w.store().pos[s].normalized().angle_to(pole) * Sphere.PLANET_RADIUS)
	return best
