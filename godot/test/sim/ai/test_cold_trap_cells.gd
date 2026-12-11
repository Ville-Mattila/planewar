extends GdUnitTestSuite
## GD-61: on a world whose only host code is `load_map` + start kits (Ai23Kit no longer marks Cold Traps), every cradle
## Cold Trap cell passes the cell checks for an Ice Extractor and at least one is placeable (`Reject.OK`).

const NOT_CELLS: Array[int] = [Build.Reject.OCCUPIED, Build.Reject.SLOPE, Build.Reject.NODE]


func test_every_cradle_cold_trap_cell_passes_the_cell_checks_and_one_is_placeable() -> void:
	var w: SimWorld = Ai23Kit.world(9)
	var b: Build = w.economy().build
	var nodes: IceNodes = w.economy().ice.nodes
	assert_int(nodes.count()).is_greater(0)
	for i: int in nodes.count():
		var cell: int = Sphere.cell_of(nodes.dir_of(i), Sphere.GRID_BUILD)
		assert_int(b.grid.flags_of(cell)).is_equal(BuildGrid.NODE | BuildGrid.COLD_TRAP)
		var r: int = b.can_place(0, Ai23Kit.def(&"ice_extractor"), cell, 0)
		assert_bool(NOT_CELLS.has(r)).override_failure_message("trap %d rejected as %d" % [i, r]).is_false()
	# the home trap is inside a build radius once a finished Outpost stands on its site (as test_planner_vs_can_place)
	var m: MapSites = Ai23Kit.sites()
	var site: Vector3 = Sphere.slerp_dir(m.home_trap(0), m.slot_dir(0), 0.05)
	assert_int(b.stamp(0, Ai23Kit.def(&"outpost"), Sphere.cell_of(site, Sphere.GRID_BUILD), 0, true)).is_greater(0)
	var home: int = Sphere.cell_of(m.home_trap(0), Sphere.GRID_BUILD)
	assert_int(b.grid.flags_of(home)).is_equal(BuildGrid.NODE | BuildGrid.COLD_TRAP)
	assert_int(b.can_place(0, Ai23Kit.def(&"ice_extractor"), home, 0)).is_equal(Build.Reject.OK)
