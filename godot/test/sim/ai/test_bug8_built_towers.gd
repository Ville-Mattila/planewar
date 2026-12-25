extends GdUnitTestSuite
## BUG-8: a tower placed with a BUILD command gets its autopilot when it is finished (BUILD_DONE), aims and hits, on the
## shipped defs and the shipped driver (`Bug8Kit`).
## timing: runaway guards only (R0 B.17 A-97)

const HZ: int = Bug8Kit.HZ
const TOWERS: Array[StringName] = [&"autocannon_turret", &"flak_battery", &"missile_tower", &"rail_lance"]


# The real path for one def: BUILD, assembly, BUILD_DONE, an enemy Dart in range for 30 s.
func _built_tower_hits(id: StringName) -> void:
	var w: SimWorld = Bug8Kit.world()
	var d: AiDriver = Bug8Kit.driver(w)
	var tw: int = Bug8Kit.place(w, id)
	assert_int(tw).override_failure_message("%s: BUILD refused" % id).is_not_equal(0)
	assert_bool(Bug8Kit.finish(w, tw)).override_failure_message("%s: never finished" % id).is_true()
	var foe: int = Bug8Kit.raider(w, tw, 400.0, Bug8Kit.height_in(id))
	var hits: int = Bug8Kit.shoot(w, tw, foe, 30 * HZ)
	assert_bool(w.view().visible_to(0, foe)).is_true()
	assert_int(d.state.cls[EntityId.slot(tw)]).override_failure_message("%s: no autopilot" % id).is_equal(AiClassTable.tower_class(Bug8Kit.content()))
	assert_int(hits).override_failure_message("%s: no hit in 30 s" % id).is_greater(0)
	assert_float(w.store().hp[EntityId.slot(foe)]).is_less(Bug8Kit.TANK_HP)


func test_a_built_autocannon_turret_hits_a_raider() -> void:
	_built_tower_hits(TOWERS[0])


func test_a_built_flak_battery_hits_a_raider() -> void:
	_built_tower_hits(TOWERS[1])


func test_a_built_missile_tower_hits_a_raider() -> void:
	_built_tower_hits(TOWERS[2])


func test_a_built_rail_lance_hits_a_raider() -> void:
	_built_tower_hits(TOWERS[3])
