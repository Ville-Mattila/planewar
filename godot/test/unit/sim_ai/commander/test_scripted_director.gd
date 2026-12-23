extends GdUnitTestSuite
## AI-34 contract (05 s7.10; commander/scripted/MODULE.md): the script grammar (`ScriptPlace`, `ScriptStep`,
## `OpeningBook.compile`), `ScriptedDirector` on a real world (wave composition and route legs, tags, orders, pings,
## replace / prepend / reactive, the tier cap) and the S4 bytes (`CommanderBrain` FORMAT 5).

const HZ: int = 30
const SLOT: int = 2


func _compile(steps: Array, extra: Dictionary = {"mode": "replace", "reactive": false}, errs: Array[String] = []) -> OpeningBook:
	var e: Dictionary = {"id": "s", "steps": steps}
	e.merge(extra)
	return OpeningBook.compile(e, Ai23Kit.content(), errs)


func _wave(n: int, when: String = "t>=1", extra: Dictionary = {}) -> Dictionary:
	var d: Dictionary = {"do": "wave", "defs": {"dart": n}, "target": "enemy_start", "when": when}
	d.merge(extra, true)
	return d


# A cradle world (slots 0 team 0, 2 team 1, start kits) with a hooked driver whose Commander plays slot 2 on `script`.
func _rig(script: OpeningBook, darts: int = 0, books: Array[OpeningBook] = []) -> Dictionary:
	var w: SimWorld = Ai23Kit.world(34, &"cradle", true)
	var cb: CommanderBrain = Ai23Kit.commander(&"cradle", books if not books.is_empty() else Ai23Kit.books())
	cb.director = ScriptedDirector.new(Ai23Kit.params(), Ai23Kit.sites(), HZ, _legs())
	cb.director.add_script(script)
	var d: AiDriver = Ai14Kit.driver(w, true, 3)
	d.set_brain(15, cb, true)
	assert_bool(d.set_bot_script(SLOT, script.id)).is_true()
	d.schedule_bot(SLOT, 1)
	var ids: PackedInt32Array = PackedInt32Array()
	var base: Vector3 = Ai23Kit.sites().slot_dir(SLOT)
	for k: int in darts:
		var _a: bool = ids.push_back(IntelKit.spawn(w, &"dart", SLOT, 1, IntelKit.at(w, base, 100.0 + 80.0 * float(k), 100.0, 250.0)))
	return {"w": w, "cb": cb, "d": d, "darts": ids}


func _legs() -> ScriptRoute:
	return ScriptRoute.from_rules(Ai23Kit.content().order_rules.raw)


func _run(r: Dictionary, seconds: float) -> void:
	var _e: Array[SimEvent] = Ai23Kit.run(r["w"], roundi(seconds * HZ))


func test_places_parse() -> void:
	assert_str(String(ScriptPlace.parse("tag:relay_east").tag)).is_equal("relay_east")
	assert_bool(ScriptPlace.parse("enemy_start").enemy_start).is_true()
	assert_object(ScriptPlace.parse("contested_field").token).is_not_null()
	assert_object(ScriptPlace.parse("tag:")).is_null()
	assert_object(ScriptPlace.parse("nowhere")).is_null()


func test_script_grammar_compiles_and_books_refuse_it() -> void:
	var b: OpeningBook = _compile([_wave(2), {"do": "ping", "ping": "ATTACK_HERE", "to": "tag:x"},
			{"do": "order", "kind": "escort", "unit": "dart", "n": 2, "to": "tag:x", "escort_mode": "focus", "focus": "tag:y"},
			{"do": "order", "kind": "move", "unit": "dart", "to": "core"}])
	assert_object(b).is_not_null()
	assert_bool(b.scripted).is_true()
	assert_int(b.kind_of(0)).is_equal(OpeningBook.Do.WAVE)
	assert_int(b.kind_of(1)).is_equal(OpeningBook.Do.PING)
	assert_int(b.kind_of(2)).is_equal(OpeningBook.Do.TASK)
	assert_int(b.kind_of(3)).is_equal(OpeningBook.Do.ORDER)   # a plain `order move` stays the s7.3 step
	for bad: Dictionary in [_wave(0), _wave(40), _wave(1, "t>=1", {"target": "bogus"}), _wave(1, "t>=1", {"defs": {"refinery": 1}}),
			{"do": "ping", "to": "core"}, {"do": "order", "kind": "patrol", "unit": "dart", "to": "tag:x"},
			{"do": "order", "kind": "escort", "unit": "dart", "to": "core"},
			{"do": "order", "kind": "attack", "unit": "dart", "to": "core", "escort_slot": 1}]:
		assert_object(_compile([bad])).override_failure_message(str(bad)).is_null()
	assert_object(_compile([_wave(1)], {"doctrine": "vanguard"})).is_null()
	assert_object(_compile([{"do": "order", "kind": "attack", "unit": "dart", "to": "tag:x"}], {"doctrine": "vanguard"})).is_null()


func test_unknown_script_is_refused() -> void:
	var r: Dictionary = _rig(_compile([_wave(1)]))
	var d: AiDriver = r["d"]
	assert_bool(d.set_bot_script(SLOT, &"nope")).is_false()
	assert_bool(AiDriver.new(Rng.new(1)).set_bot_script(SLOT, &"s")).is_false()


func test_replace_runs_no_book_and_the_wave_waits_for_the_whole_composition() -> void:
	var r: Dictionary = _rig(_compile([_wave(3)]), 2)
	var cb: CommanderBrain = r["cb"]
	var w: SimWorld = r["w"]
	_run(r, 5.0)
	assert_int(cb.host.st_cmds).is_equal(0)
	assert_int(cb.run_of(SLOT).book.n_steps).is_equal(0)
	var base: Vector3 = Ai23Kit.sites().slot_dir(SLOT)
	var third: int = IntelKit.spawn(w, &"dart", SLOT, 1, IntelKit.at(w, base, 100.0, 300.0, 250.0))
	_run(r, 2.0)
	assert_int(cb.director.st_waves).is_equal(1)
	assert_int(cb.director.slot_of(SLOT).held.size()).is_equal(3)
	var head: OrderSpec = w.view().order_head(third)
	assert_int(head.kind).is_equal(OrderSpec.Kind.ATTACK)
	var enemy: Vector3 = Ai23Kit.sites().slot_dir(0)
	assert_float(head.point.normalized().angle_to(enemy) * Sphere.PLANET_RADIUS).is_less(1.0)


func test_a_stalled_wave_is_skipped_and_a_held_unit_is_not_taken_twice() -> void:
	var r: Dictionary = _rig(_compile([_wave(2), _wave(2)]), 3)
	var cb: CommanderBrain = r["cb"]
	_run(r, 3.0)
	assert_int(cb.director.st_waves).is_equal(1)
	assert_int(cb.director.slot_of(SLOT).run.cursor).is_equal(1)
	_run(r, Ai23Kit.params().stall_s + 3.0)
	assert_int(cb.director.st_waves).is_equal(1)
	assert_int(cb.director.slot_of(SLOT).run.outcome[1]).is_equal(BookRun.SKIPPED_STALL)


# Steps the world until `run.issued` reaches `legs` or the first step closes, then one tick more (the command applies on
# the next one); false after `seconds`.
func _until_legs(r: Dictionary, run: BookRun, legs: int, seconds: float = 300.0) -> bool:
	var w: SimWorld = r["w"]
	for _t: int in roundi(seconds * HZ):
		if run.issued >= legs or run.outcome[0] != BookRun.PENDING:
			w.step()
			var _x: Array[SimEvent] = w.drain_events()
			return true
		w.step()
		var _e: Array[SimEvent] = w.drain_events()
	return false


func test_a_route_is_flown_leg_by_leg_and_ends_in_the_attack() -> void:
	var r: Dictionary = _rig(_compile([_wave(2, "t>=1", {"route": ["contested_field", "core"]})]), 2)
	var cb: CommanderBrain = r["cb"]
	var w: SimWorld = r["w"]
	var run: BookRun = cb.director.slot_of(SLOT).run
	var first: int = r["darts"][0]
	var legs: Array[Vector3] = []
	var seen: int = 0
	for _t: int in 600 * HZ:
		w.step()
		var _e: Array[SimEvent] = w.drain_events()
		if run.outcome[0] != BookRun.PENDING:
			break
		if run.issued > seen:
			seen = run.issued
			w.step()   # the command applies on the next tick
			var _x: Array[SimEvent] = w.drain_events()
			var head: OrderSpec = w.view().order_head(first)
			assert_int(head.kind).is_equal(OrderSpec.Kind.MOVE)
			if not legs.is_empty():   # the leg before was reached: a member is at its point
				var near: float = INF
				for id: int in r["darts"]:
					near = minf(near, Guidance.ground_dist(w.view().pos(id), legs[-1]))
				assert_float(near).is_less_equal(_legs().ship_m)
			legs.append(head.point)
	assert_int(legs.size()).is_equal(2)
	assert_int(run.outcome[0]).is_equal(BookRun.DONE)
	w.step()
	for id: int in r["darts"]:
		var attack: OrderSpec = w.view().order_head(id)
		assert_int(attack.kind).is_equal(OrderSpec.Kind.ATTACK)
	assert_int(cb.host.st_accepted).is_equal(3)


func test_a_leg_longer_than_the_stall_time_is_not_skipped() -> void:
	var script: OpeningBook = _compile([_wave(1, "t>=1", {"route": ["contested_field"]})])
	var r: Dictionary = _rig(script, 1)
	var cb: CommanderBrain = r["cb"]
	var p: BookParams = Ai23Kit.params()
	p.stall_s = 3.0
	var director: ScriptedDirector = ScriptedDirector.new(p, Ai23Kit.sites(), HZ, _legs())
	director.add_script(script)
	assert_bool(director.bind_script(SLOT, script.id)).is_true()
	cb.director = director
	var run: BookRun = director.slot_of(SLOT).run
	assert_bool(_until_legs(r, run, 1)).is_true()
	var w: SimWorld = r["w"]
	var start: int = w.view().tick()
	assert_bool(_until_legs(r, run, 2)).is_true()
	assert_float(float(w.view().tick() - start) / HZ).is_greater(p.stall_s + 2.0)
	assert_int(run.outcome[0]).is_equal(BookRun.DONE)


func test_a_member_that_dies_on_the_way_leaves_the_wave() -> void:
	var r: Dictionary = _rig(_compile([_wave(2, "t>=1", {"route": ["contested_field", "core"]})]), 2)
	var cb: CommanderBrain = r["cb"]
	var w: SimWorld = r["w"]
	var slot: ScriptSlot = cb.director.slot_of(SLOT)
	assert_bool(_until_legs(r, slot.run, 1)).is_true()
	var lost: int = r["darts"][0]
	w._applier.kill(EntityId.slot(lost))
	assert_bool(_until_legs(r, slot.run, 3)).is_true()
	assert_int(slot.run.outcome[0]).is_equal(BookRun.DONE)
	assert_int(w.view().order_head(r["darts"][1]).kind).is_equal(OrderSpec.Kind.ATTACK)
	assert_bool(slot.held.has(lost)).is_false()


func test_a_possessed_then_released_member_is_no_longer_reserved() -> void:
	var r: Dictionary = _rig(_compile([_wave(2, "t>=1", {"route": ["contested_field", "core"]}), _wave(1)]), 2)
	var cb: CommanderBrain = r["cb"]
	var w: SimWorld = r["w"]
	w.add_player(3, 1, &"vanguard", PlayerTable.KIND_HUMAN)
	var slot: ScriptSlot = cb.director.slot_of(SLOT)
	assert_bool(_until_legs(r, slot.run, 1)).is_true()
	var taken: int = r["darts"][0]
	assert_int(w.apply_command(Command.possess(3, taken)).code).is_equal(CommandResult.Code.ACCEPTED)
	_run(r, 3.0)
	assert_bool(slot.wave.has(taken)).is_false()
	assert_bool(slot.held.has(taken)).is_false()
	assert_int(w.apply_command(Command.release(3)).code).is_equal(CommandResult.Code.ACCEPTED)
	for _t: int in 600 * HZ:
		if slot.run.done:
			break
		w.step()
		var _e: Array[SimEvent] = w.drain_events()
	assert_int(slot.run.outcome[0]).is_equal(BookRun.DONE)
	assert_int(slot.run.outcome[1]).is_equal(BookRun.DONE)   # the released Dart was free again
	assert_int(cb.director.st_waves).is_equal(2)
	assert_int(cb.host.st_gated[CommandGovernor.Verdict.LOCKED]).is_equal(0)


func test_tagged_orders_target_only_what_the_team_knows_and_pings_drain() -> void:
	var r: Dictionary = _rig(_compile([{"do": "order", "kind": "guard", "unit": "dart", "to": "tag:ours", "when": "t>=1"},
			{"do": "order", "kind": "attack", "unit": "dart", "to": "tag:theirs", "when": "t>=1"},
			{"do": "ping", "ping": "ATTACK_HERE", "to": "tag:theirs", "when": "t>=1"},
			{"do": "order", "kind": "move", "unit": "dart", "to": "tag:missing", "when": "t>=1"}]), 2)
	var cb: CommanderBrain = r["cb"]
	var w: SimWorld = r["w"]
	var ours: int = r["darts"][1]
	var far: Vector3 = Ai23Kit.sites().slot_dir(0)
	var theirs: int = IntelKit.spawn(w, &"dart", 0, 0, IntelKit.at(w, far, 0.0, 0.0, 300.0))
	cb.director.set_tag(&"ours", ours, w.view().pos(ours))
	cb.director.set_tag(&"theirs", theirs, far)
	_run(r, 4.0)
	var run: BookRun = cb.director.slot_of(SLOT).run
	assert_int(run.outcome[0]).is_equal(BookRun.DONE)
	var guard: OrderSpec = w.view().order_head(r["darts"][0])
	assert_int(guard.kind).is_equal(OrderSpec.Kind.GUARD)
	assert_int(guard.target).is_equal(ours)
	assert_int(run.outcome[2]).is_equal(BookRun.DONE)
	assert_int(run.outcome[3]).is_equal(BookRun.SKIPPED_FAIL)
	var pings: Array[Dictionary] = cb.director.drain_pings()
	assert_int(pings.size()).is_equal(1)
	assert_str(String(pings[0]["ping"])).is_equal("ATTACK_HERE")
	assert_int(cb.director.drain_pings().size()).is_equal(0)
	# the enemy Dart is out of the team's sight: the order names its mission position, not the entity
	var attack: OrderSpec = w.view().order_head(ours)
	assert_int(attack.kind).is_equal(OrderSpec.Kind.ATTACK)
	assert_int(attack.target).is_equal(0)


func test_prepend_runs_the_script_before_the_book() -> void:
	var books: Array[OpeningBook] = [Ai23Kit.book(&"vanguard_standard")]
	var r: Dictionary = _rig(_compile([_wave(2, "t>=20")], {"mode": "prepend", "reactive": true}), 2, books)
	var cb: CommanderBrain = r["cb"]
	_run(r, 10.0)
	assert_int(cb.host.st_cmds).is_equal(0)
	assert_int(cb.run_of(SLOT).cursor).is_equal(0)
	_run(r, 15.0)
	assert_int(cb.director.st_waves).is_equal(1)
	assert_int(cb.run_of(SLOT).cursor).is_greater(0)


func test_held_units_are_freed_after_the_last_step() -> void:
	var r: Dictionary = _rig(_compile([{"do": "order", "kind": "return", "unit": "dart", "when": "t>=1"}],
			{"mode": "replace", "reactive": true}), 1)
	var cb: CommanderBrain = r["cb"]
	var c: ContentSet = Ai23Kit.content()
	var block: Dictionary = c.bot_blocks["military"]
	cb.set_military(MilitaryManager.new(MilitaryParams.from_dict(block, c, HZ), Ai23Kit.sites(), Ai23Kit.params().lock_s, HZ, c.entity_index))
	_run(r, 3.0)
	assert_bool(cb.director.slot_of(SLOT).run.done).is_true()
	assert_int(cb.director.slot_of(SLOT).held.size()).is_equal(1)
	var w: SimWorld = r["w"]
	for _k: int in 240:
		if w.view().order_head(r["darts"][0]) == null:
			break
		_run(r, 1.0)
	assert_object(w.view().order_head(r["darts"][0])).override_failure_message("the RETURN never completed").is_null()
	_run(r, 2.0)
	assert_int(cb.director.slot_of(SLOT).held.size()).is_equal(0)


func test_script_state_round_trips_and_needs_the_same_assignment() -> void:
	var script: OpeningBook = _compile([_wave(2), _wave(2, "t>=900")])
	var r: Dictionary = _rig(script, 2)
	var cb: CommanderBrain = r["cb"]
	_run(r, 3.0)
	var bytes: PackedByteArray = cb.serialize()
	assert_int(bytes[0]).is_equal(CommanderBrain.FORMAT_SCRIPT)
	var other: CommanderBrain = Ai23Kit.commander()
	other.director = ScriptedDirector.new(Ai23Kit.params(), Ai23Kit.sites(), HZ, _legs())
	other.director.add_script(script)
	assert_bool(other.set_bot_script(SLOT, script.id)).is_true()
	assert_bool(other.deserialize(bytes)).is_true()
	assert_bool(other.serialize() == bytes).is_true()
	assert_int(other.director.slot_of(SLOT).run.cursor).is_equal(1)
	assert_int(other.director.slot_of(SLOT).held.size()).is_equal(2)
	assert_bool(Ai23Kit.commander().deserialize(bytes)).is_false()
	assert_bool(other.deserialize(PackedByteArray())).is_true()
	assert_int(other.director.slot_of(SLOT).run.cursor).is_equal(0)


func test_without_a_script_the_bytes_stay_format_4() -> void:
	var w: SimWorld = Ai23Kit.world(34, &"cradle", false)
	var cb: CommanderBrain = Ai23Kit.commander()
	cb.director = ScriptedDirector.new(Ai23Kit.params(), Ai23Kit.sites(), HZ, _legs())
	var d: AiDriver = Ai14Kit.driver(w, true, 3)
	d.set_brain(15, cb, true)
	d.schedule_bot(0, 1)
	var _e: Array[SimEvent] = Ai23Kit.run(w, 60)
	assert_int(cb.serialize()[0]).is_equal(CommanderBrain.FORMAT)
