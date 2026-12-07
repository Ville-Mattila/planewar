extends GdUnitTestSuite
## AI-58: `AiSession.make` assembles the shipped AiDriver from content only. 1v1 on cradle (slots 0 and 2, vanguard), both
## slots scheduled as bots on the make()-built driver, 9,000 ticks: each side completes its book's first PRODUCE step; the
## tick of the first cross-team HIT is printed (-1: none in the window, see the PR). S4: a make()-built driver restored
## into a second make()-built one round-trips byte-equal (world + driver) and stays in step.

const HZ: int = Ai23Kit.HZ
const TICKS: int = 9000
const MAP: String = "res://content/maps/cradle"


static func _content() -> ContentSet:
	return Ai16Kit.content()


func _driver(w: SimWorld, hook: bool) -> AiDriver:
	var d: AiDriver = AiSession.make(_content(), w.terrain(), MAP, Rng.new(5), PackedInt32Array([0, 1]))
	assert_object(d).is_not_null()
	if hook:
		w.set_ai_hook(d)
	return d


func _register_start_units(d: AiDriver, w: SimWorld) -> void:
	var table: PackedByteArray = AiClassTable.from_content(_content())
	for s: int in w.store().ground:
		var cls: int = AiClassTable.class_of(table, w.store().def_id[s])
		if cls != AiClassTable.NONE:
			var _r: bool = d.register(w.store().id_of(s), cls)


func test_make_builds_every_brain_from_content() -> void:
	var w: SimWorld = Ai23Kit.world(58, &"cradle", true, &"vanguard", &"vanguard", true, _content())
	var d: AiDriver = _driver(w, false)
	var c: ContentSet = _content()
	var table: PackedByteArray = AiClassTable.from_content(c)
	for id: StringName in [&"dart", &"lancer", &"bomber", &"scout", &"harvester", &"siege_crawler"]:
		var cls: int = AiClassTable.class_of(table, c.entity_index[id])
		assert_object(d._brains[cls]).override_failure_message("no brain for %s" % id).is_not_null()
		if id != &"siege_crawler":   # ap_crawler carries no safety_min_hold_s: no overlay (as the AI-18 kit)
			assert_object(d._ov_params[cls]).override_failure_message("no overlay for %s" % id).is_not_null()
	assert_object(d._brains[AiClassTable.tower_class(c)]).is_not_null()
	assert_object(d._brains[AiSession.BOT_CLASS]).is_not_null()
	assert_object(d.threat_map(0)).is_not_null()
	assert_object(d.threat_map(1)).is_not_null()


func test_make_returns_null_without_the_blocks() -> void:
	var w: SimWorld = Ai23Kit.world(58, &"cradle", true, &"vanguard", &"vanguard", true, _content())
	var c: ContentSet = _content()
	var saved: Dictionary = c.bot_blocks.duplicate()
	c.bot_blocks.erase("opening_book")
	var d: AiDriver = AiSession.make(c, w.terrain(), MAP, Rng.new(5), PackedInt32Array([0, 1]))
	c.bot_blocks.merge(saved, true)
	assert_object(d).is_null()


func test_one_v_one_on_cradle_first_produce_and_first_hit() -> void:
	var w: SimWorld = Ai23Kit.world(58, &"cradle", true, &"vanguard", &"vanguard", true, _content())
	var d: AiDriver = _driver(w, true)
	_register_start_units(d, w)
	d.schedule_bot(0, 1)
	d.schedule_bot(2, 1)
	var cb: CommanderBrain = d._brains[AiSession.BOT_CLASS] as CommanderBrain
	var first_hit: int = -1
	for _t: int in TICKS:
		w.step()
		for e: SimEvent in w.drain_events():
			if e.kind == SimEvent.Kind.HIT and first_hit < 0 and w.view().team(e.a) != w.view().team(e.b):
				first_hit = e.tick
	print("AI-58 first cross-team HIT tick: %d" % first_hit)
	for slot: int in [0, 2]:
		var run: BookRun = cb.run_of(slot)
		assert_object(run).override_failure_message("slot %d: no run" % slot).is_not_null()
		var i: int = 0
		while i < run.book.n_steps and run.book.kind_of(i) != OpeningBook.Do.PRODUCE:
			i += 1
		assert_int(i).override_failure_message("book %s has no PRODUCE step" % run.book.id).is_less(run.book.n_steps)
		assert_int(run.outcome[i]).override_failure_message("slot %d book %s: first PRODUCE outcome %d" % [slot, run.book.id, run.outcome[i]]).is_equal(BookRun.DONE)


func test_s4_round_trip_with_make_driver() -> void:
	var w: SimWorld = Ai23Kit.world(58, &"cradle", true, &"vanguard", &"vanguard", true, _content())
	var d: AiDriver = _driver(w, true)
	_register_start_units(d, w)
	d.schedule_bot(0, 1)
	d.schedule_bot(2, 1)
	for _t: int in 60 * HZ:
		w.step()
		var _e: Array[SimEvent] = w.drain_events()
	var bytes: PackedByteArray = w.serialize()
	var d2: AiDriver = AiSession.make(_content(), w.terrain(), MAP, Rng.new(5), PackedInt32Array([0, 1]))
	var w2: SimWorld = SimWorld.deserialize(bytes, _content(), d2)
	assert_object(w2).is_not_null()
	assert_bool(w2.serialize() == bytes).is_true()
	assert_bool(d2.serialize() == d.serialize()).is_true()
	for k: int in 10 * HZ:
		w.step()
		w2.step()
		var _x: Array[SimEvent] = w.drain_events()
		var _y: Array[SimEvent] = w2.drain_events()
		if k % 5 == 0:
			assert_bool(w2.serialize() == w.serialize()).override_failure_message("diverges at +%d" % k).is_true()
	assert_bool(d2.serialize() == d.serialize()).is_true()
