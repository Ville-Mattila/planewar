extends GdUnitTestSuite
## timing: runaway guards only (R0 B.17 A-97)
## ART-17: VFX set B (07 s6): smoke puff ring, shield dome inside/outside switch, dock beam, tether and its sway,
## hover dust below 15 m, build scaffold, reduced-motion variants, wreck release ease (R0 A-179), router additions.

const R: float = Sphere.PLANET_RADIUS
const UP: Vector3 = Vector3(0.0, 0.0, 1.0)

var _view: SetBView


class SetBView extends StubSimView:
	var docks: Dictionary = {}      ## id -> dock_state
	var links: Dictionary = {}      ## id -> link id
	var progress: Dictionary = {}   ## id -> Vector3
	var shields: Dictionary = {}    ## id -> shield01
	var bases: Dictionary = {}      ## id -> Basis
	var terrain_m: float = 0.0      ## terrain_height of every direction

	func terrain_height(_dir: Vector3) -> float:
		return terrain_m

	func dock_state(id: int) -> int:
		return docks.get(id, 0)

	func link(id: int) -> int:
		return links.get(id, 0)

	func service_progress(id: int) -> Vector3:
		return progress.get(id, Vector3.ZERO)

	func shield01(id: int) -> float:
		return shields.get(id, 0.0)

	func basis(id: int) -> Basis:
		return bases.get(id, Basis.IDENTITY)


func before_test() -> void:
	_view = SetBView.new()


func _ev(kind: int, pos: Vector3 = Vector3(0.0, 0.0, R)) -> SimEvent:
	var e: SimEvent = SimEvent.new()
	e.kind = kind as SimEvent.Kind
	e.pos = pos
	return e


# --- smoke puff pool ---

func _puffs(cap: int) -> SmokePuffPool:
	var p: SmokePuffPool = auto_free(SmokePuffPool.new())
	add_child(p)
	p.setup_puffs(cap)
	return p


func test_puff_ring_never_exceeds_capacity_and_recycles_oldest() -> void:
	var p: SmokePuffPool = _puffs(100)
	for i: int in 250:
		p.emit(Vector3(0.0, 0.0, R + float(i)), 1)
	p.update(0.0)
	assert_int(p.live_count()).is_equal(100)
	assert_int(p.emitted).is_equal(250)
	assert_int(p.multimesh.visible_instance_count).is_equal(100)
	assert_int(SmokePuffPool.CAPACITY).is_equal(300)


func test_puffs_expire_after_their_life() -> void:
	var p: SmokePuffPool = _puffs(20)
	p.emit(Vector3(0.0, 0.0, R), 2)
	p.update(SmokePuffPool.LIFE_S * 0.5)
	assert_int(p.live_count()).is_equal(1)
	p.update(SmokePuffPool.LIFE_S)
	assert_int(p.live_count()).is_equal(0)


func test_puffs_emit_one_per_period_per_damaged_ship_by_threshold() -> void:
	var p: SmokePuffPool = _puffs(50)
	var hurt: int = _view.put(0, Vector3(0.0, 0.0, R + 100.0), 0, 0, 6.0, 0.4)
	var healthy: int = _view.put(1, Vector3(0.0, 0.0, R + 120.0), 0, 0, 6.0, 0.9)
	var ids: PackedInt32Array = PackedInt32Array([hurt, healthy])
	var cam: Vector3 = Vector3(0.0, 0.0, R)
	assert_int(p.observe(_view, ids, cam, 0.03, VfxRouter.SMOKE_HP01)).is_equal(0)
	assert_int(p.observe(_view, ids, cam, SmokePuffPool.EMIT_PERIOD_S, VfxRouter.SMOKE_HP01)).is_equal(1)
	assert_int(p.emitted).is_equal(1)


func test_puff_material_blends_normally_not_additive() -> void:
	var p: SmokePuffPool = _puffs(4)
	var m: ShaderMaterial = p.material_override as ShaderMaterial
	assert_bool(m.shader.code.contains("blend_mix")).is_true()


# --- shield dome ---

func _domes() -> ShieldDomePool:
	var d: ShieldDomePool = auto_free(ShieldDomePool.new())
	add_child(d)
	d.setup()
	return d


func test_is_inside_with_hysteresis() -> void:
	var c: Vector3 = Vector3(0.0, 0.0, R)
	assert_bool(ShieldDomePool.is_inside(c + Vector3(100.0, 0.0, 0.0), c, 250.0)).is_true()
	assert_bool(ShieldDomePool.is_inside(c + Vector3(300.0, 0.0, 0.0), c, 250.0)).is_false()
	assert_bool(ShieldDomePool.is_inside(c + Vector3(250.5, 0.0, 0.0), c, 250.0, true)).is_true()
	assert_bool(ShieldDomePool.is_inside(c + Vector3(250.5, 0.0, 0.0), c, 250.0, false)).is_false()


func test_dome_switches_faces_when_camera_crosses_the_surface() -> void:
	var d: ShieldDomePool = _domes()
	var c: Vector3 = Vector3(0.0, 0.0, R + 50.0)
	assert_bool(d.show_dome(7, c, 250.0, 1.0)).is_true()
	var m: ShaderMaterial = d.material_for_key(7)
	assert_int(d.update(0.016, c + Vector3(20.0, 0.0, 0.0))).is_equal(1)
	assert_float(float(m.get_shader_parameter(&"camera_inside"))).is_equal(1.0)
	assert_int(d.update(0.016, c + Vector3(400.0, 0.0, 0.0))).is_equal(0)
	assert_float(float(m.get_shader_parameter(&"camera_inside"))).is_equal(0.0)
	assert_bool(d.dome_for(7).visible).is_true()


func test_dome_cap_is_eight_and_hide_frees_a_slot() -> void:
	var d: ShieldDomePool = _domes()
	for i: int in 8:
		assert_bool(d.show_dome(i + 1, Vector3(float(i) * 10.0, 0.0, R), 100.0, 1.0)).is_true()
	assert_bool(d.show_dome(99, Vector3(0.0, 0.0, R), 100.0, 1.0)).is_false()
	d.hide_dome(3)
	assert_bool(d.show_dome(99, Vector3(0.0, 0.0, R), 100.0, 1.0)).is_true()
	assert_int(d.visible_count()).is_equal(8)


func test_ripples_cap_at_four_and_expire() -> void:
	var d: ShieldDomePool = _domes()
	var c: Vector3 = Vector3(0.0, 0.0, R)
	var _s: bool = d.show_dome(1, c, 100.0, 1.0)
	for i: int in 6:
		assert_bool(d.ripple(1, c + Vector3(100.0, float(i), 0.0))).is_true()
	var _u: int = d.update(0.1, c)
	var rip: PackedVector4Array = d.material_for_key(1).get_shader_parameter(&"ripples")
	var live: int = 0
	for v: Vector4 in rip:
		if v.w >= 0.0 and v.w < 1.0:
			live += 1
	assert_int(live).is_equal(4)
	var _u2: int = d.update(ShieldDomePool.RIPPLE_S, c)
	rip = d.material_for_key(1).get_shader_parameter(&"ripples")
	for v: Vector4 in rip:
		assert_bool(v.w < 0.0).is_true()
	assert_bool(d.ripple(55, c)).is_false()


func test_core_shield_uses_the_same_dome_via_sync_and_hides_on_collapse() -> void:
	var d: ShieldDomePool = _domes()
	var core: int = _view.put(0, Vector3(0.0, 0.0, R), 5, 0, 20.0)
	var tower: int = _view.put(1, Vector3(10.0, 0.0, R), 9, 0, 6.0)
	_view.shields[core] = 0.8
	_view.shields[tower] = 0.0
	var ids: PackedInt32Array = PackedInt32Array([core, tower])
	assert_int(d.sync(_view, ids, {5: 200.0, 9: 250.0})).is_equal(1)
	assert_float(d.dome_for(core).scale.x).is_equal(200.0)
	_view.shields[core] = 0.0
	assert_int(d.sync(_view, ids, {5: 200.0, 9: 250.0})).is_equal(0)
	assert_int(d.visible_count()).is_equal(0)


func test_dome_alpha_cap_and_reduced_motion_stops_hex_scroll() -> void:
	var d: ShieldDomePool = _domes()
	var _a: bool = d.show_dome(1, Vector3(0.0, 0.0, R), 100.0, 1.0)
	var m: ShaderMaterial = d.material_for_key(1)
	assert_float(float(m.get_shader_parameter(&"max_alpha"))).is_less_equal(0.25)
	assert_float(float(m.get_shader_parameter(&"hex_speed"))).is_greater(0.0)
	d.reduced_motion = true
	var _b: bool = d.show_dome(1, Vector3(0.0, 0.0, R), 100.0, 1.0)
	assert_float(float(m.get_shader_parameter(&"hex_speed"))).is_equal(0.0)
	var _r: bool = d.ripple(1, Vector3(100.0, 0.0, R))
	var _u: int = d.update(0.3, Vector3(0.0, 0.0, R))
	var rip: PackedVector4Array = m.get_shader_parameter(&"ripples")
	assert_float(rip[0].w).is_equal_approx(ShieldDomePool.STATIC_RIPPLE_AGE, 0.0001)


# --- dock beam and tether ---

func _beams() -> SpanBeamPool:
	var b: SpanBeamPool = auto_free(SpanBeamPool.new())
	add_child(b)
	b.setup()
	return b


func test_dock_tone_picks_the_first_unfinished_service() -> void:
	assert_int(SpanBeamDriver.dock_tone(Vector3(0.5, 0.0, 0.0))).is_equal(SpanBeamPool.Tone.FUEL)
	assert_int(SpanBeamDriver.dock_tone(Vector3(1.0, 0.2, 0.0))).is_equal(SpanBeamPool.Tone.AMMO)
	assert_int(SpanBeamDriver.dock_tone(Vector3(1.0, 1.0, 0.9))).is_equal(SpanBeamPool.Tone.REPAIR)
	assert_int(SpanBeamDriver.dock_tone(Vector3.ONE)).is_equal(-1)


func test_dock_beam_spans_pad_to_docked_ship() -> void:
	var b: SpanBeamPool = _beams()
	var drv: SpanBeamDriver = SpanBeamDriver.new(b)
	var pad: int = _view.put(0, Vector3(0.0, 0.0, R), 1)
	var ship: int = _view.put(1, Vector3(0.0, 0.0, R + 20.0), 2)
	_view.docks[ship] = 2
	_view.links[ship] = pad
	_view.progress[ship] = Vector3(0.4, 0.0, 0.0)
	var ids: PackedInt32Array = PackedInt32Array([ship])
	assert_int(drv.observe(_view, ids, PackedInt32Array(), Vector3(0.0, 0.0, R), 0.016)).is_equal(1)
	assert_int(b.visible_count()).is_equal(1)
	_view.progress[ship] = Vector3.ONE   # service done: beam off
	assert_int(drv.observe(_view, ids, PackedInt32Array(), Vector3(0.0, 0.0, R), 0.016)).is_equal(0)
	assert_int(b.visible_count()).is_equal(0)


func test_span_pool_caps_at_eight() -> void:
	var b: SpanBeamPool = _beams()
	b.begin()
	for i: int in 12:
		var _a: bool = b.add(Vector3.ZERO, Vector3(0.0, 0.0, 10.0 + float(i)), 1.0, SpanBeamPool.Tone.TETHER)
	b.commit()
	assert_int(b.visible_count()).is_equal(8)
	assert_int(b.dropped).is_equal(4)


func test_tether_drawn_only_where_the_link_is_known() -> void:
	var b: SpanBeamPool = _beams()
	var drv: SpanBeamDriver = SpanBeamDriver.new(b)
	var hauler: int = _view.put(0, Vector3(0.0, 0.0, R + 100.0), 3)
	var wreck: int = _view.put(0, Vector3(0.0, 0.0, R + 75.0), 4, 0, 6.0, 1.0, true)
	var cam: Vector3 = Vector3(0.0, 0.0, R)
	var w: PackedInt32Array = PackedInt32Array([wreck])
	assert_int(drv.observe(_view, PackedInt32Array(), w, cam, 0.016)).is_equal(0)   # link 0 = field unknown
	_view.links[wreck] = hauler
	assert_int(drv.observe(_view, PackedInt32Array(), w, cam, 0.016)).is_equal(1)
	assert_int(drv.sway.tracked()).is_equal(1)
	_view.links.erase(wreck)
	var _n: int = drv.observe(_view, PackedInt32Array(), w, cam, 0.016)
	assert_int(drv.sway.tracked()).is_equal(0)


func test_tether_sway_follows_yaw_rate_critically_damped() -> void:
	var s: TetherSway = TetherSway.new()
	var peak: float = 0.0
	for i: int in 120:
		peak = maxf(peak, absf(s.step(1, 0.5, 1.0 / 60.0)))
	assert_float(peak).is_less_equal(TetherSway.MAX_M)
	assert_float(peak).is_between(TetherSway.GAIN_M_PER_RAD_S * 0.5 * 0.9, TetherSway.GAIN_M_PER_RAD_S * 0.5 * 1.01)
	var off: float = 0.0
	for i: int in 180:
		off = s.step(1, 0.0, 1.0 / 60.0)
	assert_float(absf(off)).is_less(0.05)
	assert_float(s.step(1, 5.0, 10.0)).is_less_equal(TetherSway.MAX_M)
	s.reduced_motion = true
	assert_float(s.step(1, 1.0, 0.016)).is_equal(0.0)


func test_reduced_motion_freezes_the_beam_scroll() -> void:
	var b: SpanBeamPool = _beams()
	b.begin()
	var _a: bool = b.add(Vector3.ZERO, Vector3(0.0, 0.0, 10.0), 1.0, SpanBeamPool.Tone.REPAIR)
	assert_bool((b.material_for(SpanBeamPool.Tone.REPAIR).get_shader_parameter(&"scroll") as Vector2) != Vector2.ZERO).is_true()
	b.reduced_motion = true
	b.begin()
	var _c: bool = b.add(Vector3.ZERO, Vector3(0.0, 0.0, 10.0), 1.0, SpanBeamPool.Tone.REPAIR)
	assert_vector(b.material_for(SpanBeamPool.Tone.REPAIR).get_shader_parameter(&"scroll") as Vector2).is_equal(Vector2.ZERO)


# --- hover dust ---

func _dust() -> HoverDust:
	var pool: VfxPool = auto_free(VfxPool.new())
	add_child(pool)
	pool.setup(32)
	return HoverDust.new(pool)


func test_wants_plume_rule() -> void:
	assert_bool(HoverDust.wants_plume(10.0, 0, 0.0)).is_true()
	assert_bool(HoverDust.wants_plume(14.9, 0, 5.0)).is_true()
	assert_bool(HoverDust.wants_plume(15.0, 0, 0.0)).is_false()
	assert_bool(HoverDust.wants_plume(200.0, 1, 0.0)).is_true()   # landing assist over a pad
	assert_bool(HoverDust.wants_plume(1.0, 2, 0.0)).is_false()    # docked
	assert_bool(HoverDust.wants_plume(5.0, 0, 80.0)).is_false()   # climbing out fast


func test_hovering_ship_below_15_m_raises_dust_plume_above_does_not() -> void:
	var dust: HoverDust = _dust()
	var low: int = _view.put(0, Vector3(0.0, 0.0, R + 10.0), 1)
	var high: int = _view.put(1, Vector3(50.0, 0.0, R + 100.0), 1)
	var ids: PackedInt32Array = PackedInt32Array([low, high])
	var cam: Vector3 = Vector3(0.0, 0.0, R + 30.0)
	assert_int(dust.observe(_view, ids, cam, 0.016)).is_equal(1)
	assert_str(String(dust.pool.last_id)).is_equal("vfx_dust_plume")
	assert_int(dust.pool.live_of(&"vfx_dust_plume")).is_equal(1)
	assert_int(dust.observe(_view, ids, cam, 0.016)).is_equal(0)   # same period
	assert_int(dust.observe(_view, ids, cam, HoverDust.PERIOD_S)).is_equal(1)


func test_terrain_height_lifts_the_ground_reference() -> void:
	var p: Vector3 = Vector3(0.0, 0.0, R + 20.0)
	assert_float(HoverDust.altitude(_view, p)).is_equal_approx(20.0, 0.01)
	_view.terrain_m = 12.0
	assert_float(HoverDust.altitude(_view, p)).is_equal_approx(8.0, 0.01)
	var dust: HoverDust = _dust()
	var ship: int = _view.put(0, p, 1)
	assert_int(dust.observe(_view, PackedInt32Array([ship]), Vector3(0.0, 0.0, R), 0.016)).is_equal(1)   # 8 m over terrain
	_view.terrain_m = 0.0
	assert_int(dust.observe(_view, PackedInt32Array([ship]), Vector3(0.0, 0.0, R), HoverDust.PERIOD_S)).is_equal(0)   # 20 m


# --- build scaffold ---

func test_scaffold_cage_shrinks_with_progress_and_vanishes() -> void:
	var t0: Transform3D = BuildScaffoldPool.cage_transform(Vector3.ZERO, Basis.IDENTITY, 10.0, 0.0)
	var t5: Transform3D = BuildScaffoldPool.cage_transform(Vector3.ZERO, Basis.IDENTITY, 10.0, 0.5)
	assert_float(t0.basis.get_scale().y).is_equal_approx(20.0, 0.001)
	assert_float(t5.basis.get_scale().y).is_equal_approx(10.0, 0.001)
	assert_float(t5.origin.y).is_equal_approx(5.0, 0.001)   # unbuilt top half: from y 0 to 10
	var t1: Transform3D = BuildScaffoldPool.cage_transform(Vector3.ZERO, Basis.IDENTITY, 10.0, 1.0)
	assert_float(t1.basis.get_scale().y).is_equal_approx(0.0, 0.001)


func test_scaffold_pool_draws_only_buildings_in_progress_up_to_60() -> void:
	var s: BuildScaffoldPool = auto_free(BuildScaffoldPool.new())
	add_child(s)
	s.setup_scaffold()
	var ids: PackedInt32Array = PackedInt32Array()
	for i: int in 70:
		var id: int = _view.put(i, Vector3(float(i), 0.0, R), 1, 0, 8.0, 0.3)
		_view.flag_bits[id] = BuildScaffoldPool.FLAG_BUILDING
		var _a: bool = ids.push_back(id)
	var done: int = _view.put(80, Vector3(0.0, 0.0, R), 1, 0, 8.0, 1.0)
	_view.flag_bits[done] = BuildScaffoldPool.FLAG_BUILDING
	var _b: bool = ids.push_back(done)
	var plain: int = _view.put(81, Vector3(0.0, 0.0, R), 1, 0, 8.0, 0.2)
	var _c: bool = ids.push_back(plain)
	assert_int(s.observe(_view, ids, Vector3(0.0, 0.0, R))).is_equal(60)
	assert_int(s.multimesh.visible_instance_count).is_equal(60)


# --- wreck ease (R0 A-179) ---

func test_wreck_ease_pure_endpoints_and_monotone() -> void:
	var a: Vector3 = Vector3(0.0, 0.0, R + 8.0)
	var b: Vector3 = Vector3(0.0, 0.0, R)
	assert_vector(WreckEase.eased(a, b, 0.0)).is_equal(a)
	assert_vector(WreckEase.eased(a, b, WreckEase.EASE_S)).is_equal(b)
	assert_float(WreckEase.eased(a, b, WreckEase.EASE_S * 0.5).z).is_equal_approx(R + 4.0, 0.001)


func test_wreck_view_eases_from_towed_pose_to_rest_after_untethered() -> void:
	var e: WreckEase = WreckEase.new()
	var hauler: int = _view.put(0, Vector3(0.0, 0.0, R + 100.0), 3)
	var wreck: int = _view.put(0, Vector3(0.0, 0.0, R + 92.0), 4, 0, 6.0, 1.0, true)
	_view.links[wreck] = hauler
	var w: PackedInt32Array = PackedInt32Array([wreck])
	e.observe(_view, w, 0.016)
	_view.links.erase(wreck)
	_view.positions[wreck] = Vector3(0.0, 0.0, R)   # sim rest position on the UNTETHERED tick
	assert_bool(e.released(wreck)).is_true()
	assert_float(e.position_for(wreck, _view.pos(wreck)).z).is_equal_approx(R + 92.0, 0.001)
	e.observe(_view, w, WreckEase.EASE_S * 0.5)
	var mid: float = e.position_for(wreck, _view.pos(wreck)).z
	assert_float(mid).is_between(R + 1.0, R + 91.0)
	e.observe(_view, w, WreckEase.EASE_S)
	assert_vector(e.position_for(wreck, _view.pos(wreck))).is_equal(Vector3(0.0, 0.0, R))
	assert_bool(e.easing(wreck)).is_false()
	assert_bool(e.released(999)).is_false()


func test_wreck_ease_snaps_under_reduced_motion() -> void:
	var e: WreckEase = WreckEase.new()
	e.reduced_motion = true
	var hauler: int = _view.put(0, Vector3(0.0, 0.0, R + 100.0), 3)
	var wreck: int = _view.put(0, Vector3(0.0, 0.0, R + 92.0), 4, 0, 6.0, 1.0, true)
	_view.links[wreck] = hauler
	e.observe(_view, PackedInt32Array([wreck]), 0.016)
	assert_bool(e.released(wreck)).is_false()
	assert_vector(e.position_for(wreck, Vector3(1.0, 2.0, 3.0))).is_equal(Vector3(1.0, 2.0, 3.0))


# --- pool static variant and router additions ---

func _router() -> VfxRouter:
	var pool: VfxPool = auto_free(VfxPool.new())
	add_child(pool)
	pool.setup(64)
	return VfxRouter.new(pool)


func test_spawn_static_holds_size_then_fades() -> void:
	var pool: VfxPool = auto_free(VfxPool.new())
	add_child(pool)
	pool.setup(8)
	assert_bool(pool.spawn_static(&"vfx_possess_pulse", Vector3(0.0, 0.0, R), 0.3)).is_true()
	var batch: VfxBatch = pool.get_child(VfxCatalog.shape(&"vfx_possess_pulse")) as VfxBatch
	var s1: float = batch.transform_of(0).basis.x.length()
	pool.update(0.05)
	pool.update(0.05)
	assert_float(batch.transform_of(0).basis.x.length()).is_equal_approx(s1, 0.0001)   # size is never rewritten
	assert_float(batch.custom_of(0).b).is_equal(VfxPool.MODE_STATIC)   # no swell in the shader
	assert_float(batch.custom_of(0).g).is_equal_approx(0.3, 0.0001)
	pool.update(0.3)
	assert_int(pool.active_count()).is_equal(0)


func test_router_alert_ring_needs_a_location_and_goes_static_when_reduced() -> void:
	var r: VfxRouter = _router()
	assert_int(r.handle(_ev(SimEvent.Kind.ALERT), _view)).is_equal(1)
	assert_str(String(r.pool.last_id)).is_equal("vfx_alert_ring")
	assert_int(r.handle(_ev(SimEvent.Kind.ALERT, Vector3.ZERO), _view)).is_equal(0)
	r.reduced_motion = true
	assert_int(r.handle(_ev(SimEvent.Kind.POSSESSED), _view)).is_equal(1)
	assert_str(String(r.pool.last_id)).is_equal("vfx_possess_pulse")


func test_router_core_loss_is_the_reactor_explosion() -> void:
	var r: VfxRouter = _router()
	var core: int = _view.put(0, Vector3(0.0, 0.0, R), 7)
	r.reactor_def = 7
	var e: SimEvent = _ev(SimEvent.Kind.STRUCTURE_LOST)
	e.a = core
	assert_int(r.handle(e, _view)).is_equal(1)
	assert_str(String(r.pool.last_id)).is_equal("vfx_explosion_reactor")
	var other: int = _view.put(1, Vector3(0.0, 0.0, R), 8)
	e.a = other
	var _h: int = r.handle(e, _view)
	assert_str(String(r.pool.last_id)).is_equal("vfx_explosion_structure")


func test_router_hit_smoke_goes_to_the_puff_ring_when_attached() -> void:
	var r: VfxRouter = _router()
	r.puffs = _puffs(20)
	var tgt: int = _view.put(0, Vector3(0.0, 0.0, R), 1, 0, 6.0, 0.3)
	var e: SimEvent = _ev(SimEvent.Kind.HIT)
	e.a = tgt
	e.value = 10.0
	assert_int(r.handle(e, _view)).is_equal(2)
	assert_int(r.puffs.emitted).is_equal(1)
	assert_int(r.pool.live_of(VfxRouter.SMOKE_ID)).is_equal(0)


func test_router_shield_collapse_hides_dome_and_untethered_starts_ease() -> void:
	var r: VfxRouter = _router()
	r.domes = _domes()
	var _s: bool = r.domes.show_dome(5, Vector3(0.0, 0.0, R), 100.0, 1.0)
	var e: SimEvent = _ev(SimEvent.Kind.SHIELD_COLLAPSE)
	e.a = 5
	var _h: int = r.handle(e, _view)
	assert_int(r.domes.visible_count()).is_equal(0)
	r.wreck_ease = WreckEase.new()
	var hauler: int = _view.put(0, Vector3(0.0, 0.0, R + 100.0), 3)
	var wreck: int = _view.put(0, Vector3(0.0, 0.0, R + 92.0), 4, 0, 6.0, 1.0, true)
	_view.links[wreck] = hauler
	r.wreck_ease.observe(_view, PackedInt32Array([wreck]), 0.016)
	var u: SimEvent = _ev(SimEvent.Kind.UNTETHERED)
	u.a = wreck
	var _h2: int = r.handle(u, _view)
	assert_bool(r.wreck_ease.easing(wreck)).is_true()


func test_aggregate_wires_router_and_runs_a_frame() -> void:
	var r: VfxRouter = _router()
	var b: VfxSetB = auto_free(VfxSetB.new())
	add_child(b)
	b.setup(r.pool, r)
	b.set_reduced_motion(true, r)
	assert_bool(r.reduced_motion).is_true()
	assert_bool(b.domes.reduced_motion).is_true()
	assert_object(r.puffs).is_same(b.puffs)
	var low: int = _view.put(0, Vector3(0.0, 0.0, R + 8.0), 1, 0, 6.0, 0.2)
	var ships: PackedInt32Array = PackedInt32Array([low])
	b.update(_view, ships, PackedInt32Array(), PackedInt32Array(), Vector3(0.0, 0.0, R), SmokePuffPool.EMIT_PERIOD_S)
	assert_int(b.puffs.emitted).is_equal(1)
	assert_int(r.pool.live_of(&"vfx_dust_plume")).is_equal(1)


func test_tracking_tables_evict_one_stale_id_and_keep_in_flight_state() -> void:
	# WreckEase: 70 towed wrecks, the first one released mid-flight; overflow must not drop its ease.
	var e: WreckEase = WreckEase.new()
	var hauler: int = _view.put(0, Vector3(0.0, 0.0, R + 100.0), 3)
	var first: int = 0
	var ids: PackedInt32Array = PackedInt32Array()
	for i: int in 70:
		var w: int = _view.put(i + 1, Vector3(float(i), 0.0, R + 90.0), 4, 0, 6.0, 1.0, true)
		_view.links[w] = hauler
		var _a: bool = ids.push_back(w)
		if i == 0:
			first = w
			e.observe(_view, PackedInt32Array([w]), 0.016)
	assert_bool(e.released(first)).is_true()
	e.observe(_view, ids, 0.1)
	e.observe(_view, ids, 0.1)
	assert_bool(e.easing(first)).is_true()
	assert_float(e.position_for(first, Vector3(0.0, 0.0, R)).z).is_greater(R + 1.0)
	# TetherSway keeps its springs up to the cap and replaces one at a time.
	var s: TetherSway = TetherSway.new()
	for i: int in 70:
		var _o: float = s.step(i, 0.5, 0.016)
	assert_int(s.tracked()).is_equal(TetherSway.MAX_TRACKED)
	# HoverDust: 140 hovering ships; the table stays capped without forgetting the recent ones.
	var dust: HoverDust = _dust()
	var ships: PackedInt32Array = PackedInt32Array()
	for i: int in 140:
		var _p: bool = ships.push_back(_view.put(100 + i, Vector3(float(i), 0.0, R + 5.0), 1))
	var _n: int = dust.observe(_view, ships, Vector3(0.0, 0.0, R), 0.016)
	assert_int(dust._last.size()).is_less_equal(HoverDust.MAX_TRACKED)
	assert_bool(dust._last.has(ships[139])).is_true()


func test_update_with_caps_filled_reports_frame_time() -> void:
	var r: VfxRouter = _router()
	var b: VfxSetB = auto_free(VfxSetB.new())
	add_child(b)
	b.setup(r.pool, r)
	var ships: PackedInt32Array = PackedInt32Array()
	var structs: PackedInt32Array = PackedInt32Array()
	var wrecks: PackedInt32Array = PackedInt32Array()
	var hauler: int = _view.put(0, Vector3(0.0, 0.0, R + 60.0), 3, 0, 6.0, 0.2)
	for i: int in 60:
		var s: int = _view.put(i + 1, Vector3(float(i), 0.0, R + 40.0), 1, 0, 6.0, 0.2)
		var _a: bool = ships.push_back(s)
		var st: int = _view.put(100 + i, Vector3(float(i), 20.0, R), 6, 0, 8.0, 0.4)
		_view.flag_bits[st] = BuildScaffoldPool.FLAG_BUILDING
		var _b: bool = structs.push_back(st)
	for i: int in 8:
		var w: int = _view.put(200 + i, Vector3(float(i), 0.0, R + 30.0), 4, 0, 6.0, 1.0, true)
		_view.links[w] = hauler
		var _c: bool = wrecks.push_back(w)
		_view.shields[structs[i]] = 1.0
	b.dome_radius_by_def[6] = 50.0
	var cam: Vector3 = Vector3(0.0, 0.0, R)
	for f: int in 30:
		b.update(_view, ships, structs, wrecks, cam, SmokePuffPool.EMIT_PERIOD_S)
	var t0: int = Time.get_ticks_usec()
	var frames: int = 60
	for f: int in frames:
		b.update(_view, ships, structs, wrecks, cam, SmokePuffPool.EMIT_PERIOD_S)
	var ms: float = float(Time.get_ticks_usec() - t0) / 1000.0 / float(frames)
	print("ART-17 perf (report-only): VfxSetB.update with caps filled = %.3f ms/frame (puffs %d, domes %d)" % [ms, b.puffs.live_count(), b.domes.shown])
	assert_int(b.puffs.live_count()).is_greater(0)
	assert_int(b.domes.shown).is_equal(8)
