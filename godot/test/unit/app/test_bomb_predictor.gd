extends GdUnitTestSuite
## UX-39: the 06 s6.3 predictor behind AssistContext.bomb_hit_predicted. The impact of a possessed Dart is predicted in a
## reference world; an identical world (same spawns, same ticks: other entities never touch a ship) then holds an enemy
## 14 m (true) and 16 m (false) from that impact, measured to a structure footprint edge and to a ground unit's centre.

const R: float = Sphere.PLANET_RADIUS
const FAR: Vector3 = Vector3(-R, 0.0, 0.0)

var _c: ContentSet


func before_test() -> void:
	_c = WorldTestKit.content()


## The scene: a Dart (slot 0, team 0) flying east at 300 m, an `other` entity spawned at `at`, the Dart possessed. Returns
## [world, dart id, filler] after the possess step.
func _scene(other: StringName, owner: int, team: int, at: Vector3) -> Array:
	var w: SimWorld = WorldTestKit.world(7)
	var dart: int = WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(300.0), Vector3(0.0, 120.0, 0.0))
	var _o: int = WorldTestKit.spawn(w, other, owner, team, at)
	assert_int(w.apply_command(Command.possess(0, dart)).code).is_equal(CommandResult.Code.ACCEPTED)
	w.step()
	var _e: Array[SimEvent] = w.drain_events()
	var f: AssistContextFiller = AssistContextFiller.new(_c)
	f.on_possess(dart, w.view())
	return [w, dart, f]


func _reference_impact() -> Vector3:
	var s: Array = _scene(&"harvester", 1, 1, FAR)
	var w: SimWorld = s[0]
	var f: AssistContextFiller = s[2]
	var r: Vector4 = f.predictor.impact(w.view().pos(s[1] as int), w.view().vel(s[1] as int), w.terrain())
	assert_bool(Ballistics.has_impact(r)).is_true()
	return Vector3(r.x, r.y, r.z)


func _predicted(other: StringName, owner: int, team: int, gap: float, extent: float) -> bool:
	var impact: Vector3 = _reference_impact()
	var at: Vector3 = (impact + Vector3(0.0, 0.0, 1.0) * (gap + extent)).normalized() * impact.length()
	var s: Array = _scene(other, owner, team, at)
	var w: SimWorld = s[0]
	var f: AssistContextFiller = s[2]
	f.fill(s[1] as int, 0, w.view(), w.terrain())
	assert_bool(f.ctx.secondary_is_bomb).is_true()
	return f.ctx.bomb_hit_predicted


func _half_extent(def: StringName) -> float:
	var sd: StructureDef = _c.structures[int(_c.entity_index[def]) - DefRanges.STRUCTURE_BASE]
	return float(maxi(sd.footprint[0], sd.footprint[1])) * 0.5 * BombPredictor.cell_m()


func test_ground_unit_at_14_m_true_16_m_false() -> void:
	assert_bool(_predicted(&"harvester", 1, 1, 14.0, 0.0)).is_true()
	assert_bool(_predicted(&"harvester", 1, 1, 16.0, 0.0)).is_false()


func test_structure_footprint_edge_at_14_m_true_16_m_false() -> void:
	var half: float = _half_extent(&"refinery")
	assert_float(half).is_greater(10.0)   # a real footprint, not the centre point
	assert_bool(_predicted(&"refinery", 1, 1, 14.0, half)).is_true()
	assert_bool(_predicted(&"refinery", 1, 1, 16.0, half)).is_false()


func test_structure_centre_is_beyond_15_m_but_the_footprint_counts() -> void:
	var half: float = _half_extent(&"refinery")
	assert_bool(_predicted(&"refinery", 1, 1, 0.0, half + 14.0)).is_true()   # centre 14 m past the edge: still a hit on the edge
	assert_bool(_predicted(&"refinery", 1, 1, 0.0, half + 16.0)).is_false()


func test_a_friendly_ground_unit_or_structure_is_never_a_hit() -> void:
	assert_bool(_predicted(&"harvester", 0, 0, 0.0, 0.0)).is_false()
	assert_bool(_predicted(&"refinery", 0, 0, 0.0, 0.0)).is_false()


func test_prediction_runs_at_15_hz_and_holds_between_runs() -> void:
	var s: Array = _scene(&"harvester", 1, 1, FAR)
	var w: SimWorld = s[0]
	var f: AssistContextFiller = s[2]
	f.fill(s[1] as int, 0, w.view(), w.terrain())
	f.ctx.bomb_hit_predicted = true   # a marker: the next tick (2 ticks per run at 30 Hz) must not recompute it
	w.step()
	f.fill(s[1] as int, 0, w.view(), w.terrain())
	assert_bool(f.ctx.bomb_hit_predicted).is_true()
	w.step()
	f.fill(s[1] as int, 0, w.view(), w.terrain())
	assert_bool(f.ctx.bomb_hit_predicted).is_false()   # recomputed: nothing near the impact


func test_no_prediction_without_a_bomb_secondary() -> void:
	var w: SimWorld = WorldTestKit.world(7)
	var lancer: int = WorldTestKit.spawn(w, &"lancer", 0, 0, WorldTestKit.at(300.0), Vector3(0.0, 120.0, 0.0))
	var _h: int = WorldTestKit.spawn(w, &"harvester", 1, 1, WorldTestKit.at(0.0, 0.0))   # right below it
	assert_int(w.apply_command(Command.possess(0, lancer)).code).is_equal(CommandResult.Code.ACCEPTED)
	w.step()
	var f: AssistContextFiller = AssistContextFiller.new(_c)
	f.on_possess(lancer, w.view())
	f.fill(lancer, 0, w.view(), w.terrain())
	assert_bool(f.ctx.valid).is_true()
	assert_bool(f.ctx.secondary_is_bomb).is_false()
	assert_bool(f.ctx.bomb_hit_predicted).is_false()


func test_context_is_invalid_for_a_ship_nobody_possesses() -> void:
	var w: SimWorld = WorldTestKit.world(7)
	var dart: int = WorldTestKit.spawn(w, &"dart", 0, 0, WorldTestKit.at(300.0), Vector3(0.0, 120.0, 0.0))
	var f: AssistContextFiller = AssistContextFiller.new(_c)
	f.on_possess(dart, w.view())
	f.fill(dart, 0, w.view(), w.terrain())
	assert_bool(f.ctx.valid).is_false()   # view.possessor(dart) is -1, not slot 0
	f.on_possess(0, w.view())
	assert_bool(f.ctx.secondary_is_bomb).is_false()
