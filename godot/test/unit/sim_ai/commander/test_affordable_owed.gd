extends GdUnitTestSuite
## AI-52 (R0 B.34 A-169, 05 s7.3): `CommanderHost.affordable` reads `SimView.stockpile(team) - SimView.team_owed(team)`: the
## Ore and Ice the sim has not yet charged for the TEAM's QUEUED sites (the slot's own and a teammate's) are not available.
## `ctx.ore` / `ctx.ice` (the `ore>=X` terms) stay the on-hand amounts.

func _world() -> SimWorld:
	var w: SimWorld = Ai23Kit.world(52, &"cradle", false)
	w.add_player(1, 0, &"vanguard", PlayerTable.KIND_HUMAN)   # a teammate of slot 0
	return w


func _host(w: SimWorld) -> CommanderHost:
	var h: CommanderHost = Ai23Kit.commander().host
	h.bind_think(w.view(), null, null, 0, 0, 3, PackedInt32Array())
	return h


# Leaves the team's pool at exactly one Outpost's cost.
func _pool_one_outpost(w: SimWorld) -> int:
	var outpost: int = Ai23Kit.def(&"outpost")
	var oc: ContentSet = Ai23Kit.content()
	var cost: int = 0
	for sd: StructureDef in oc.structures:
		if sd.def_id == outpost:
			cost = sd.cost_ore
	var st: Vector3 = w.view().stockpile(0)
	assert_bool(w.economy().economy.try_spend(0, int(st.x) - cost, 0)).is_true()
	return outpost


func _queue_site(w: SimWorld, slot: int, def_id: int) -> void:
	var cell: int = Sphere.cell_of(Vector3(0.0, 1.0, 0.0) if slot == 1 else Vector3(0.0, 0.0, 1.0), Sphere.GRID_BUILD)
	var s: int = EntityId.slot(w.economy().build.stamp(slot, def_id, cell, 0, false))
	assert_int(s).is_greater(0)
	w.economy().construction.enrol(s)


func test_a_teammates_queued_site_makes_the_next_build_unaffordable() -> void:
	var w: SimWorld = _world()
	var outpost: int = _pool_one_outpost(w)
	assert_bool(_host(w).affordable(0, outpost, 1)).is_true()
	_queue_site(w, 1, outpost)
	assert_float(w.view().team_owed(0).x).is_greater(0.0)
	assert_bool(_host(w).affordable(0, outpost, 1)).is_false()   # on hand: one Outpost; owed: one Outpost


func test_the_slots_own_queued_site_is_owed_too() -> void:
	var w: SimWorld = _world()
	var outpost: int = _pool_one_outpost(w)
	_queue_site(w, 0, outpost)
	assert_bool(_host(w).affordable(0, outpost, 1)).is_false()


func test_a_surplus_beyond_the_owed_amount_stays_affordable() -> void:
	var w: SimWorld = _world()
	var outpost: int = _pool_one_outpost(w)
	_queue_site(w, 1, outpost)
	var owed: Vector2 = w.view().team_owed(0)
	w.economy().economy.credit(0, int(owed.x), 0)   # a second Outpost's worth on hand
	assert_bool(_host(w).affordable(0, outpost, 1)).is_true()
