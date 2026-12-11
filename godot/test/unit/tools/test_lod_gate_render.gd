extends GdUnitTestSuite
## ART-36: the pure helpers of godot/tools/lod_gate_render.gd (bit packing and switch distance). The rendering itself needs a
## real renderer and is covered by `python tools/art/lod_gate.py --selftest` in the CI xvfb job; tools/tests/test_lod_gate.py
## holds the Python mirror of these two functions.

const Render: GDScript = preload("res://tools/lod_gate_render.gd")


func test_pack_mask_is_row_major_msb_first() -> void:
	var img: Image = Image.create(8, 8, false, Image.FORMAT_RGB8)
	img.fill(Color.BLACK)
	img.set_pixel(0, 0, Color.WHITE)
	img.set_pixel(7, 0, Color.WHITE)
	img.set_pixel(1, 1, Color.WHITE)
	var packed: PackedByteArray = Render.pack_mask(img)
	assert_int(packed.size()).is_equal(8)
	assert_int(packed[0]).is_equal(0x81)
	assert_int(packed[1]).is_equal(0x40)
	assert_int(packed[2]).is_equal(0)


func test_pack_mask_thresholds_at_half() -> void:
	var img: Image = Image.create(8, 8, false, Image.FORMAT_RGB8)
	img.fill(Color(0.4, 0.4, 0.4))
	img.set_pixel(3, 0, Color(0.6, 0.6, 0.6))
	var packed: PackedByteArray = Render.pack_mask(img)
	assert_int(packed[0]).is_equal(0x10)


func test_clamp_distance_keeps_the_camera_outside_the_model() -> void:
	# 6x8x0 box: radius 5 m, clamp 5.25 m
	assert_float(Render.clamp_distance(0.1, Vector3(6.0, 8.0, 0.0))).is_equal_approx(5.25, 0.001)
	assert_float(Render.clamp_distance(50.0, Vector3(6.0, 8.0, 0.0))).is_equal_approx(50.0, 0.001)


func test_switch_distance_matches_the_python_mirror() -> void:
	# 256 px wide, 90 deg fov -> focal 128 px; 0.5 m error at 1 px -> 64 m (tools/tests/test_lod_gate.py::SwitchDistance)
	assert_float(Render.switch_distance(0.5, 1.0, 256, 90.0)).is_equal_approx(64.0, 0.001)
	assert_float(Render.switch_distance(0.5, 3.0, 256, 90.0)).is_equal_approx(64.0 / 3.0, 0.001)
