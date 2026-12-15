extends GdUnitTestSuite
## GhostTracker (UX-23; docs/06 s7.4 fog ghosts).

const OOV: int = Protocol.RosterRemoveReason.OUT_OF_VISION


func test_out_of_vision_makes_a_ghost_other_reasons_do_not() -> void:
	var g: GhostTracker = GhostTracker.new(0)
	g.on_removed(1, Protocol.RosterRemoveReason.LEFT_INTEREST, 3, 1, Vector3.ONE, 0.0)
	g.on_removed(2, Protocol.RosterRemoveReason.DEATH, 3, 1, Vector3.ONE, 0.0)
	assert_int(g.count()).is_equal(0)
	g.on_removed(3, OOV, 3, 1, Vector3.ONE, 0.0)
	assert_int(g.count()).is_equal(1)
	assert_vector(g.list()[0].pos).is_equal(Vector3.ONE)


func test_friendly_leaving_vision_is_no_ghost() -> void:
	var g: GhostTracker = GhostTracker.new(0)
	g.on_removed(1, OOV, 3, 0, Vector3.ZERO, 0.0)
	assert_int(g.count()).is_equal(0)


func test_alpha_fades_80_to_20_over_30s() -> void:
	var g: GhostTracker = GhostTracker.new(0)
	g.on_removed(1, OOV, 3, 1, Vector3.ZERO, 10.0)
	var gh: GhostTracker.Ghost = g.list()[0]
	assert_float(GhostTracker.alpha(gh, 10.0)).is_equal_approx(0.8, 0.0001)
	assert_float(GhostTracker.alpha(gh, 25.0)).is_equal_approx(0.5, 0.0001)
	assert_float(GhostTracker.alpha(gh, 39.9)).is_equal_approx(0.2, 0.01)
	assert_float(GhostTracker.alpha(gh, 40.0)).is_equal(0.0)


func test_drop_on_sighting_death_and_after_30s() -> void:
	var g: GhostTracker = GhostTracker.new(0)
	g.on_removed(1, OOV, 3, 1, Vector3.ZERO, 0.0)
	g.on_removed(2, OOV, 3, 1, Vector3.ZERO, 0.0)
	g.on_removed(3, OOV, 3, 1, Vector3.ZERO, 0.0)
	g.on_sighted(1)
	g.on_removed(2, Protocol.RosterRemoveReason.DEATH, 3, 1, Vector3.ZERO, 5.0)
	assert_int(g.count()).is_equal(1)
	g.tick(29.9)
	assert_int(g.count()).is_equal(1)
	g.tick(30.0)
	assert_int(g.count()).is_equal(0)
