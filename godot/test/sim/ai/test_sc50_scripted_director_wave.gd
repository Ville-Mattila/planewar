extends GdUnitTestSuite
## SC-50 scripted_director_wave (05 s11.2, AI-34): a `tiny_test` mission stub with a bot script (`mode` replace,
## `reactive` false) sending one wave at 1:00, on the shipped driver (`AiSession.make`). Pass: the wave is ordered on the
## scripted tick (+ the Normal tier's reaction delay); no opening-book commands (nothing built or produced); the rate cap
## holds in every 60 s window.

const HZ: int = 30
const MAP: StringName = &"tiny_test"
const MISSION: String = "res://test/sim/ai/sc50_mission.json"
const SCRIPTS: String = "res://test/sim/ai/sc50_scripts.json"
const WAVE_S: int = 60
const RUN_S: int = 150


func _script_def() -> BuildOrderDef:
	var v: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SCRIPTS))
	var list: Array = v["build_orders"]
	var first: Dictionary = list[0]
	return BuildOrderDef.from_dict(first)


func test_sc50_scripted_wave_on_the_scripted_tick() -> void:
	var m: MissionDef = MissionDef.from_json(FileAccess.get_file_as_string(MISSION))
	assert_bool(m.is_valid()).override_failure_message(str(m.errors)).is_true()
	var bot: Dictionary = m.bots[0]
	var slot: int = int(bot["slot"])
	var c: ContentSet = Ai16Kit.content()
	var w: SimWorld = Ai23Kit.world(50, MAP, false, &"vanguard", &"vanguard", true, c)
	w.add_player(slot, 1, StringName(str(bot["doctrine"])), PlayerTable.KIND_BOT)
	c.build_orders.append(_script_def())
	var d: AiDriver = AiSession.make(c, w.terrain(), "res://content/maps/tiny_test", Rng.new(50), PackedInt32Array([0, 1]))
	c.build_orders.pop_back()
	assert_object(d).override_failure_message(AiSession.last_error).is_not_null()
	w.set_ai_hook(d)
	assert_bool(d.set_bot_script(slot, StringName(str(bot["script"])))).is_true()
	d.add_bot(slot, StringName(str(bot["difficulty"])))
	var cb: CommanderBrain = d.bot_brain() as CommanderBrain
	var feats: Dictionary = Ai23Kit.features(MAP)
	var starts: Array = feats["start_slots"]
	var start0: Dictionary = starts[0]
	var relay: Vector3 = Ai23Kit._vec(start0["dir"])
	cb.director.set_tag(&"relay_east", 0, relay)
	var base: Vector3 = Ai23Kit.sites(MAP).slot_dir(slot)
	var darts: PackedInt32Array = PackedInt32Array()
	for k: int in 3:
		var _a: bool = darts.push_back(IntelKit.spawn(w, &"dart", slot, 1, IntelKit.at(w, base, 100.0 + 80.0 * float(k), 100.0, 250.0)))
	var ordered: int = -1
	var cmd_ticks: Array[int] = []
	var built: int = 0
	var seen_cmds: int = 0
	while w.view().tick() < RUN_S * HZ:
		w.step()
		for e: SimEvent in w.drain_events():
			if e.kind == SimEvent.Kind.BUILD_STARTED or e.kind == SimEvent.Kind.LAUNCHED:
				built += 1
		for _n: int in cb.host.st_cmds - seen_cmds:
			cmd_ticks.append(w.view().tick())
		seen_cmds = cb.host.st_cmds
		var head: OrderSpec = w.view().order_head(darts[0])
		if ordered < 0 and head != null and head.kind == OrderSpec.Kind.ATTACK and head.issuer == slot:
			ordered = head.issue_tick
			_check_wave(w, darts, slot, relay)
	var reaction: int = 2 * HZ   # Normal `reaction_delay_s` (bot_promises)
	assert_int(ordered).override_failure_message("no wave order; verdicts %s" % str(cb.host.st_by_code)).is_between(WAVE_S * HZ, WAVE_S * HZ + reaction)
	assert_int(cb.director.st_waves).is_equal(1)
	assert_int(cb.host.st_cmds).override_failure_message("the wave is one order, nothing else").is_equal(1)
	assert_int(cb.host.st_accepted).is_equal(1)
	assert_int(built).override_failure_message("no opening book: nothing built or launched").is_equal(0)
	assert_int(cb.run_of(slot).book.n_steps).is_equal(0)
	var cap: int = 40   # Normal `max_commands_per_min`
	for i: int in cmd_ticks.size():
		var n: int = 0
		for t: int in cmd_ticks:
			if t >= cmd_ticks[i] and t < cmd_ticks[i] + 60 * HZ:
				n += 1
		assert_int(n).is_less_equal(cap)


func test_the_shipped_m05_script_runs_with_the_reactive_managers() -> void:
	var c: ContentSet = Ai16Kit.content()
	var w: SimWorld = Ai23Kit.world(51, &"cradle", true, &"vanguard", &"bulwark", true, c)
	var d: AiDriver = AiSession.make(c, w.terrain(), "res://content/maps/cradle", Rng.new(51), PackedInt32Array([0, 1]))
	assert_object(d).override_failure_message(AiSession.last_error).is_not_null()
	w.set_ai_hook(d)
	assert_bool(d.set_bot_script(2, &"m05_marrow_dusk")).is_true()
	d.add_bot(2, &"normal")
	var cb: CommanderBrain = d.bot_brain() as CommanderBrain
	for _t: int in 60 * HZ:
		w.step()
		var _e: Array[SimEvent] = w.drain_events()
	assert_int(cb.run_of(2).book.n_steps).override_failure_message("replace: no opening book").is_equal(0)
	assert_int(cb.economy.st_thinks).override_failure_message("reactive from the start").is_greater(0)
	assert_int(cb.director.slot_of(2).run.cursor).override_failure_message("the wave waits for 14:00").is_equal(0)


# SD6: a save in the middle of a wave (legs sent, members held, a tag target, a ping not yet drained) restores with
# `set_bot_script` alone and runs on byte-identical.
func test_a_mid_wave_save_restores_without_set_tag() -> void:
	var c: ContentSet = Ai16Kit.content()
	var w: SimWorld = Ai23Kit.world(52, &"cradle", true, &"vanguard", &"vanguard", true, c)
	var d: AiDriver = _midwave_driver(w)
	w.set_ai_hook(d)
	d.add_bot(2, &"normal")
	var cb: CommanderBrain = d.bot_brain() as CommanderBrain
	var base: Vector3 = Ai23Kit.sites().slot_dir(2)
	for k: int in 2:
		var _id: int = IntelKit.spawn(w, &"dart", 2, 1, IntelKit.at(w, base, 100.0 + 80.0 * float(k), 100.0, 250.0))
	cb.director.set_tag(&"relay", 0, Ai23Kit.sites().slot_dir(0))
	var slot: ScriptSlot = cb.director.slot_of(2)
	for _t: int in 3 * HZ:
		if slot.run.issued > 0:
			break
		w.step()
		var _e: Array[SimEvent] = w.drain_events()
	assert_int(slot.run.issued).is_greater(0)
	assert_int(slot.wave.size()).is_equal(2)
	var bytes: PackedByteArray = w.serialize()   # between legs: the first is sent, its point not yet behind them
	var d2: AiDriver = _midwave_driver(w)
	var w2: SimWorld = SimWorld.deserialize(bytes, c, d2)
	assert_object(w2).is_not_null()
	assert_bool(w2.serialize() == bytes).is_true()
	for k: int in 300 * 30:
		if slot.run.outcome[1] != BookRun.PENDING and k >= 300:
			break
		w.step()
		w2.step()
		var _x: Array[SimEvent] = w.drain_events()
		var _y: Array[SimEvent] = w2.drain_events()
		if k % 30 == 0 and w2.serialize() != w.serialize():
			assert_int(k).override_failure_message("diverges at +%d" % k).is_equal(-1)
			break
	assert_bool(w2.serialize() == w.serialize()).is_true()
	var cb2: CommanderBrain = d2.bot_brain() as CommanderBrain
	assert_int(cb2.director.slot_of(2).run.outcome[1]).is_equal(BookRun.DONE)
	assert_int(cb2.director.drain_pings().size()).is_equal(1)
	assert_int(cb.director.drain_pings().size()).is_equal(1)


# A shipped driver with a ping then a three-leg wave script bound to slot 2 (session configuration only).
func _midwave_driver(w: SimWorld) -> AiDriver:
	var c: ContentSet = Ai16Kit.content()
	c.build_orders.append(BuildOrderDef.from_dict({"id": "sc50_midwave", "status": "core", "tags": [], "mode": "replace",
			"reactive": false, "steps": [{"do": "ping", "ping": "ATTACK_HERE", "to": "tag:relay"},
			{"do": "wave", "defs": {"dart": 2}, "target": "tag:relay", "route": ["core", "contested_field", "tag:relay"]}]}))
	var d: AiDriver = AiSession.make(c, w.terrain(), "res://content/maps/cradle", Rng.new(52), PackedInt32Array([0, 1]))
	c.build_orders.pop_back()
	var _ok: bool = d.set_bot_script(2, &"sc50_midwave")
	return d


# Every member carries the one ATTACK at the tag's mission point (no entity id: the tag places nothing the team sees).
func _check_wave(w: SimWorld, darts: PackedInt32Array, slot: int, relay: Vector3) -> void:
	for id: int in darts:
		var h: OrderSpec = w.view().order_head(id)
		assert_bool(h != null and h.kind == OrderSpec.Kind.ATTACK and h.issuer == slot).is_true()
		assert_int(h.target).is_equal(0)
		assert_float(h.point.normalized().angle_to(relay) * Sphere.PLANET_RADIUS).is_less(1.0)
