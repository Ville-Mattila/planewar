extends GdUnitTestSuite
## APP-03 / 02 s16.2 REACH_GATES: the rings in the world, the next one told apart by shape, and the screen-edge marker.

const R: float = 90.0

var _points: PackedVector3Array = PackedVector3Array([Vector3(0, 6400, 0), Vector3(800, 6300, 0), Vector3(1500, 6200, 200)])


func _rings() -> GateRings:
	var g: GateRings = auto_free(GateRings.new())
	add_child(g)
	g.set_gates(_points, R)
	return g


func test_a_ring_stands_at_each_gate_with_the_gate_radius() -> void:
	var g: GateRings = _rings()
	for i: int in 3:
		var ring: MeshInstance3D = g.ring(i)
		assert_vector(ring.position).is_equal_approx(_points[i], Vector3.ONE * 0.01)
		assert_float((ring.mesh as TorusMesh).outer_radius).is_equal(R)
		assert_float(absf(ring.basis.y.normalized().dot(_points[i].normalized()))).is_less(0.01)   # upright


func test_the_next_gate_differs_by_shape_and_passed_ones_are_gone() -> void:
	var g: GateRings = _rings()
	g.set_next(1)
	assert_bool(g.ring(0).visible).is_false()
	assert_bool(g.ring(1).visible and g.ring(2).visible).is_true()
	var next: TorusMesh = g.ring(1).mesh
	var later: TorusMesh = g.ring(2).mesh
	assert_float(next.outer_radius - next.inner_radius).is_greater(2.0 * (later.outer_radius - later.inner_radius))
	assert_bool((g.ring(1).get_child(0) as Node3D).visible).is_true()    # the pointers
	assert_bool((g.ring(2).get_child(0) as Node3D).visible).is_false()
	g.set_next(3)
	assert_bool(g.ring(2).visible).is_false()


func test_the_marker_shows_only_while_the_next_gate_is_out_of_view() -> void:
	var g: GateRings = _rings()
	var camera: Camera3D = auto_free(Camera3D.new())
	add_child(camera)
	camera.current = true
	camera.far = 20000.0
	camera.look_at_from_position(_points[0] + Vector3(0, 0, 600), _points[0], Vector3.UP)
	g.update_marker(camera)
	assert_bool(g.marker.visible).is_false()
	camera.look_at_from_position(_points[0] + Vector3(0, 0, 600), _points[0] + Vector3(0, 0, 1200), Vector3.UP)
	g.update_marker(camera)
	assert_bool(g.marker.visible).is_true()
	g.set_next(3)
	g.update_marker(camera)
	assert_bool(g.marker.visible).is_false()


func test_the_edge_point_is_on_the_side_of_the_target() -> void:
	var size: Vector2 = Vector2(1000, 600)
	var right: Vector2 = GateRings.edge_point(Vector3(10, 0, -1), size)
	assert_float(right.x).is_equal_approx(1000.0 - GateRings.MARGIN_PX, 0.01)
	assert_float(right.y).is_equal_approx(300.0, 0.01)
	var below_behind: Vector2 = GateRings.edge_point(Vector3(0, -5, 5), size)
	assert_float(below_behind.y).is_equal_approx(600.0 - GateRings.MARGIN_PX, 0.01)
	var dead_behind: Vector2 = GateRings.edge_point(Vector3(0, 0, 5), size)
	assert_float(dead_behind.y).is_equal_approx(600.0 - GateRings.MARGIN_PX, 0.01)
