extends GdUnitTestSuite
## R0 B.34 A-165: the W12 pick rule as one pure static `Assist.dock_pick(ship_pos, ids, pos, reach_m) -> int` (0 = none): the
## nearest candidate by centre distance <= reach_m (`<=` hooks), the lowest slot on a tie. `Salvage.claim_docks` calls it.

const R: float = 100.0


func _id(slot: int) -> int:
	return EntityId.make(slot, 1)


func test_none_when_empty_or_out_of_reach() -> void:
	assert_int(Assist.dock_pick(Vector3.ZERO, PackedInt64Array(), PackedVector3Array(), R)).is_equal(0)
	assert_int(Assist.dock_pick(Vector3.ZERO, PackedInt64Array([_id(9000)]), PackedVector3Array([Vector3(100.5, 0, 0)]), R)).is_equal(0)


func test_the_reach_boundary_hooks() -> void:
	var ids: PackedInt64Array = PackedInt64Array([_id(9000)])
	assert_int(Assist.dock_pick(Vector3.ZERO, ids, PackedVector3Array([Vector3(R, 0, 0)]), R)).is_equal(ids[0])


func test_the_nearest_wins_whatever_the_order() -> void:
	var ids: PackedInt64Array = PackedInt64Array([_id(9000), _id(9001), _id(9002)])
	var pos: PackedVector3Array = PackedVector3Array([Vector3(50, 0, 0), Vector3(10, 0, 0), Vector3(30, 0, 0)])
	assert_int(Assist.dock_pick(Vector3.ZERO, ids, pos, R)).is_equal(ids[1])


func test_the_lowest_slot_wins_a_tie_even_listed_last() -> void:
	var ids: PackedInt64Array = PackedInt64Array([_id(9005), _id(9001), _id(9003)])
	var pos: PackedVector3Array = PackedVector3Array([Vector3(0, 20, 0), Vector3(20, 0, 0), Vector3(0, 0, 20)])
	assert_int(Assist.dock_pick(Vector3.ZERO, ids, pos, R)).is_equal(ids[1])


func test_it_reads_only_its_arguments() -> void:
	var ids: PackedInt64Array = PackedInt64Array([_id(9000)])
	var pos: PackedVector3Array = PackedVector3Array([Vector3(5, 0, 0)])
	assert_int(Assist.dock_pick(Vector3.ZERO, ids, pos, R)).is_equal(Assist.dock_pick(Vector3.ZERO, ids, pos, R))
	assert_int(ids.size()).is_equal(1)
