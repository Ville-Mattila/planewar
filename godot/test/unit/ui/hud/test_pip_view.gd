extends GdUnitTestSuite
## UX-15 PipView / PipSchematic / PipMath (06 s5.6): the 2D schematic maths and dots, the SubViewport set-up (shared world, no
## MSAA, no positional shadows, coarse LOD, VFX layer culled), automatic 2D fallback and its latch, tap, flash redraw.

const R: float = Sphere.PLANET_RADIUS


func _policy(tier: StringName) -> PipPolicy:
	var p: PipPolicy = PipPolicy.new()
	p.configure(CameraTuning.load_file(), tier, false, false)
	return p


func _view(tier: StringName = &"high") -> PipView:
	var cam: PipCamera = PipCamera.new(CameraTuning.load_file())
	cam.set_home(Vector3.RIGHT * R)
	var v: PipView = PipView.new()
	v.bind(cam, _policy(tier), null, 0)
	add_child(v)
	auto_free(v)
	return v


func test_offset_is_north_up_and_scaled_to_the_radius() -> void:
	var f: Vector3 = Vector3.RIGHT
	var fr: Basis = Sphere.tangent_frame(f)
	var east: Vector3 = (f * R + fr.x * 750.0).normalized()
	var north: Vector3 = (f * R + fr.y * 750.0).normalized()
	var o_e: Vector2 = PipMath.offset(f, east, 1500.0, 90.0)
	var o_n: Vector2 = PipMath.offset(f, north, 1500.0, 90.0)
	assert_float(o_e.x).is_equal_approx(45.0, 0.5)
	assert_float(o_e.y).is_equal_approx(0.0, 0.5)
	assert_float(o_n.x).is_equal_approx(0.0, 0.5)
	assert_float(o_n.y).is_equal_approx(-45.0, 0.5)   # north is up the screen
	assert_vector(PipMath.offset(f, f * R, 1500.0, 90.0)).is_equal_approx(Vector2.ZERO, Vector2.ONE * 1e-3)
	assert_vector(PipMath.offset(f, Vector3.ZERO, 1500.0, 90.0)).is_equal(Vector2.ZERO)


func test_in_panel_clips_to_the_rectangle() -> void:
	assert_bool(PipMath.in_panel(Vector2(159.0, 89.0), Vector2(160.0, 90.0))).is_true()
	assert_bool(PipMath.in_panel(Vector2(161.0, 0.0), Vector2(160.0, 90.0))).is_false()
	assert_bool(PipMath.in_panel(Vector2(0.0, -91.0), Vector2(160.0, 90.0))).is_false()


func test_patch_centre_texel_is_the_focus_and_a_null_terrain_is_flat() -> void:
	var d: Vector3 = PipMath.patch_dir(Vector3.RIGHT, 12, 12, 24, 1500.0)
	assert_float(d.angle_to(Vector3.RIGHT) * R).is_less(100.0)
	var img: Image = PipMath.patch_image(null, Vector3.RIGHT, 1500.0)
	assert_int(img.get_width()).is_equal(PipMath.PATCH_N)
	assert_float(img.get_pixel(3, 4).r).is_equal_approx(PipMath.SHADE_LO, 0.005)


func test_label_keys_exist_in_the_locale() -> void:
	for t: int in 3:
		var key: StringName = PipMath.label_key(t)
		assert_str(String(key)).starts_with("hud.pip.")
	assert_str(String(PipMath.label_key(PipCamera.Target.PINNED))).is_equal("hud.pip.pinned")


func test_viewport_is_set_up_cheap_and_shares_the_world() -> void:
	var v: PipView = _view()
	assert_vector(v.viewport.size).is_equal(Vector2i(320, 180))
	assert_int(v.viewport.msaa_3d).is_equal(Viewport.MSAA_DISABLED)
	assert_int(v.viewport.positional_shadow_atlas_size).is_equal(0)
	assert_bool(v.viewport.own_world_3d).is_false()
	assert_object(v.viewport.world_3d).is_null()   # none of its own: it uses the parent viewport's world
	assert_float(v.viewport.mesh_lod_threshold).is_equal_approx(get_viewport().mesh_lod_threshold * 2.0, 1e-4)
	assert_int(v.camera3d.cull_mask & PipView.VFX_LAYER_BIT).is_equal(0)   # particles are culled
	assert_int(v.camera3d.cull_mask & 1).is_equal(1)
	assert_float(v.camera3d.far).is_equal(CamMath.FAR_PLANE)


func test_high_renders_every_third_frame_and_places_the_camera_over_the_target() -> void:
	var v: PipView = _view()
	v._process(1.0 / 60.0)   # the first frame renders (dirty)
	assert_int(v.renders).is_equal(1)
	assert_float(v.camera3d.global_position.length()).is_equal_approx(R + 700.0, 0.5)
	for i: int in 9:
		v._process(1.0 / 60.0)
	assert_int(v.renders).is_between(3, 5)
	assert_bool(v._tex.visible).is_true()
	assert_bool(v.schematic.visible).is_false()


func test_low_tier_draws_the_schematic_and_never_renders_a_second_3d_view() -> void:
	var v: PipView = _view(&"low")
	for i: int in 60:
		v._process(1.0 / 60.0)
	assert_int(v.renders).is_equal(0)
	assert_int(v.viewport.render_target_update_mode).is_equal(SubViewport.UPDATE_DISABLED)
	assert_bool(v.schematic.visible).is_true()
	assert_bool(v._tex.visible).is_false()


func test_over_budget_draw_calls_switch_to_the_schematic_automatically() -> void:
	var v: PipView = _view()
	var seen: Array[int] = []
	var _c: int = v.mode_changed.connect(func(m: int) -> void: seen.append(m))
	v.policy.feed_draw_calls(0)
	for i: int in v.policy.over_budget_frames:
		v.policy.feed_draw_calls(v.policy.budget() + 1)
	v._process(1.0 / 60.0)
	assert_int(v.policy.mode()).is_equal(PipPolicy.Mode.SCHEMATIC)
	assert_bool(v.schematic.visible).is_true()
	assert_array(seen).contains([PipPolicy.Mode.SCHEMATIC])


func test_slow_main_view_switches_to_the_schematic_automatically() -> void:
	var v: PipView = _view()
	v.target_fps = 60
	for i: int in 60:
		v._process(0.06)
	assert_int(v.policy.why()).is_equal(PipPolicy.Why.SLOW_MAIN)
	assert_bool(v.schematic.visible).is_true()


func test_a_tap_emits_tapped() -> void:
	var v: PipView = _view()
	var n: Array[int] = [0]
	var _c: int = v.tapped.connect(func() -> void: n[0] += 1)
	var ev: InputEventMouseButton = InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	v._gui_input(ev)
	ev.button_index = MOUSE_BUTTON_RIGHT
	v._gui_input(ev)
	var t: InputEventScreenTouch = InputEventScreenTouch.new()
	t.pressed = true
	v._gui_input(t)
	assert_int(n[0]).is_equal(2)


func test_profile_sets_the_panel_size_in_du() -> void:
	var v: PipView = _view()
	v.set_profile(UiScale.Profile.COMPACT)
	assert_vector(v.size).is_equal(Vector2(160.0, 90.0))
	v.set_profile(UiScale.Profile.REGULAR)
	assert_vector(v.size).is_equal(Vector2(320.0, 180.0))


func test_schematic_draws_a_dot_per_visible_ship_and_structure_in_the_panel() -> void:
	var v: PipView = _view(&"low")
	v.size = Vector2(320.0, 180.0)
	v.schematic.size = v.size
	v.schematic.set_focus(Vector3.RIGHT)
	var mv: PipMockView = PipMockView.new()
	mv.add(1, 0, PipMath.KIND_SHIP, Vector3.RIGHT * (R + 100.0))
	mv.add(2, 1, PipMath.KIND_SHIP, (Vector3.RIGHT * R + Vector3.UP * 400.0).normalized() * R)
	mv.add(3, 0, 2, (Vector3.RIGHT * R + Vector3.BACK * 200.0).normalized() * R)
	mv.add(4, 1, PipMath.KIND_SHIP, (Vector3.RIGHT * R + Vector3.UP * 5000.0).normalized() * R)   # far outside the panel
	mv.hidden[2] = true                                                                                # not visible to team 0
	v.schematic.refresh(mv, 0)
	assert_int(v.schematic.dots).is_equal(2)
	assert_int(mv.last_mask & (1 << 0)).is_not_equal(0)   # structures (EntityStore kind 0) are asked for
	assert_int(mv.last_mask & (1 << PipMath.KIND_SHIP)).is_not_equal(0)


func test_schematic_patch_fills_the_whole_panel_with_the_panel_aspect_and_shows_relief() -> void:
	var v: PipView = _view(&"low")
	v.size = Vector2(320.0, 180.0)
	v.schematic.size = Vector2(320.0, 180.0)
	v.schematic.set_focus(Vector3.RIGHT)
	var ps: Vector2i = v.schematic.patch_size()
	assert_float(float(ps.x) / float(ps.y)).is_equal_approx(320.0 / 180.0, 0.03)
	var terrain: Terrain = Terrain.new()
	assert_int(terrain.load_map("res://content/maps/cradle")).is_equal(OK)
	var img: Image = PipMath.patch_image(terrain, Vector3.RIGHT, 1500.0, PipMath.PATCH_N, 320.0 / 180.0)
	assert_int(img.get_width()).is_equal(PipMath.patch_width(PipMath.PATCH_N, 320.0 / 180.0))
	var lo: float = 1.0
	var hi: float = 0.0
	for y: int in img.get_height():
		for x: int in img.get_width():
			lo = minf(lo, img.get_pixel(x, y).r)
			hi = maxf(hi, img.get_pixel(x, y).r)
	assert_float(hi - lo).is_greater(0.05)   # relief shows, the patch is not one flat grey
