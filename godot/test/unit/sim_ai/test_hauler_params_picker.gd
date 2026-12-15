extends GdUnitTestSuite
## AI-15: HaulerParams (the `hauler` block of ap_hauler plus the defs it reads, nothing typed in code) and HaulerPicker (the
## ferry / drop / tow choice points on `SimView` only).


func test_params_read_the_shipped_defs() -> void:
	var c: ContentSet = Ai15Kit.content()
	var p: HaulerParams = HaulerParams.from_content(c, Ai15Kit.ap(), Ai15Kit.ship(&"hauler"))
	assert_object(p).is_not_null()
	assert_float(p.pick_buffer01).is_equal(0.5)
	assert_float(p.tow_scan).is_equal(800.0)
	assert_float(p.tow_clear).is_equal(1000.0)
	assert_float(p.deliver_m).is_equal(c.economy.salvage_deliver_m)
	assert_float(p.v_loaded).is_equal(Ai15Kit.ship(&"hauler").v_cruise_loaded)
	assert_int(p.extractor[Ai15Kit.def_id(&"ice_extractor")]).is_equal(1)
	assert_int(p.refinery[Ai15Kit.def_id(&"refinery")]).is_equal(1)
	assert_int(p.open_pad[Ai15Kit.def_id(&"relay_station")]).is_equal(1)
	assert_int(p.open_pad[Ai15Kit.def_id(&"refinery")]).is_equal(0)
	assert_float(p.pipe_m[Ai15Kit.def_id(&"refinery")]).is_greater(0.0)


func test_params_refuse_a_def_without_the_block_or_a_ship_that_cannot_haul() -> void:
	var c: ContentSet = Ai15Kit.content()
	var ap: Dictionary = Ai15Kit.ap().duplicate(true)
	var _e: bool = ap.erase("hauler")
	assert_object(HaulerParams.from_content(c, ap, Ai15Kit.ship(&"hauler"))).is_null()
	assert_object(HaulerParams.from_content(c, Ai15Kit.ap(), Ai15Kit.ship(&"dart"))).is_null()


func test_the_picker_prefers_a_full_near_extractor_and_skips_empty_ones() -> void:
	var w: SimWorld = Ai15Kit.world(5)
	var d: AiDriver = Ai15Kit.driver(w)
	var hp: HaulerParams = Ai15Kit.brain_of(d).hp
	var h: int = Ai15Kit.hauler(w, d, 0, Ai15Kit.above(w, Ai15Kit.dir_at(0.0), 150.0), Vector3(0, 40, 0), Vector3(0, 1, 0))
	var near_empty: int = Ai15Kit.extractor(w, 400.0, 1.0, 10.0)
	var far_full: int = Ai15Kit.extractor(w, 2400.0, 1.0, 400.0)
	var near_full: int = Ai15Kit.extractor(w, 1200.0, 1.0, 380.0)
	var foe_full: int = Ai15Kit.extractor(w, 300.0, 1.0, 400.0, Ai15Kit.FOE)
	w.step()
	var v: SimView = w.view()
	var pick: int = HaulerPicker.pick_extractor(h, v, hp, d.state, Ai15Kit.ship(&"hauler").v_cruise)
	assert_int(pick).is_equal(near_full)
	assert_int(pick).is_not_equal(near_empty)
	assert_int(pick).is_not_equal(foe_full)
	assert_int(far_full).is_not_equal(0)


func test_the_refinery_pick_leaves_out_the_piped_one() -> void:
	var w: SimWorld = Ai15Kit.world(5)
	var d: AiDriver = Ai15Kit.driver(w)
	var hp: HaulerParams = Ai15Kit.brain_of(d).hp
	var h: int = Ai15Kit.hauler(w, d, 0, Ai15Kit.above(w, Ai15Kit.dir_at(0.0), 150.0), Vector3(0, 40, 0), Vector3(0, 1, 0))
	var ext: int = Ai15Kit.extractor(w, 2000.0, 1.0, 400.0)
	var piped: int = Ai15Kit.put(w, &"refinery", 0, 2100.0)   # inside the pipe radius of the Extractor: the pipe already does it
	var open: int = Ai15Kit.put(w, &"refinery", 0, -1500.0)
	w.step()
	assert_int(HaulerPicker.pick_refinery(h, w.view(), hp, d.state, ext)).is_equal(open)
	assert_int(HaulerPicker.pick_refinery(h, w.view(), hp, d.state, 0)).is_not_equal(0)
	assert_int(piped).is_not_equal(open)


func test_beside_is_inside_the_sim_reach_and_outside_the_footprint() -> void:
	var w: SimWorld = Ai15Kit.world(5)
	var d: AiDriver = Ai15Kit.driver(w)
	var hp: HaulerParams = Ai15Kit.brain_of(d).hp
	var ref: int = Ai15Kit.put(w, &"refinery", 0, 1000.0)
	w.step()
	var from: Vector3 = Ai15Kit.above(w, Ai15Kit.dir_at(0.0), 150.0)
	var at: Vector3 = HaulerPicker.beside(ref, w.view(), hp, w.terrain(), HaulerPicker.spot_toward(ref, from, w.view()))
	var gd: float = Guidance.ground_dist(at, w.view().pos(ref))
	assert_float(gd).is_greater(w.view().radius(ref))
	assert_float(gd).is_less(w.view().radius(ref) + hp.deliver_m)
	assert_float(Guidance.ground_dist(at, from)).is_less(Guidance.ground_dist(w.view().pos(ref), from))   # the spot on the side the Hauler is on


func test_the_eight_spots_are_a_ship_length_apart() -> void:
	var w: SimWorld = Ai15Kit.world(5)
	var d: AiDriver = Ai15Kit.driver(w)
	var hp: HaulerParams = Ai15Kit.brain_of(d).hp
	var ref: int = Ai15Kit.put(w, &"refinery", 0, 1000.0)
	w.step()
	var r: float = Ai15Kit.ship(&"hauler").bounding_radius
	var least: float = INF
	for i: int in 8:
		for j: int in range(i + 1, 8):
			least = minf(least, HaulerPicker.beside(ref, w.view(), hp, w.terrain(), i).distance_to(HaulerPicker.beside(ref, w.view(), hp, w.terrain(), j)))
	assert_float(least).is_greater(4.0 * r)   # two hovering Haulers on neighbouring spots do not touch
