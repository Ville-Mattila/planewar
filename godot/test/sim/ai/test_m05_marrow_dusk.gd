extends GdUnitTestSuite
## AI-34: the shipped `m05_marrow_dusk` under M5's rules (02 s16.2, s16.3 example): mode `campaign` on rimewater with the
## moving sun, an idle human on slot 2, Marrow (Normal, Bulwark) on slot 6, played past 14:00. Pass: the dusk assault is
## two ordered waves. A long scenario (28,800 ticks): ci.yml keeps it out of `sim-ai-c`.

const HZ: int = 30
const MAP: StringName = &"rimewater"
const PLAYER: int = 2
const MARROW: int = 6
const RUN_S: int = 960
const SUN_PERIOD_S: float = 2160.0
const SUN_PHASE_DEG: float = 90.0


func test_both_dusk_waves_are_ordered_under_campaign_rules() -> void:
	var c: ContentSet = Ai16Kit.content()
	var mr: MatchRules = Ai27Kit.rules(&"campaign")
	mr.sun_period_s = SUN_PERIOD_S
	mr.sun_phase_deg = SUN_PHASE_DEG
	var w: SimWorld = SimWorld.new(c)
	var map: MapDef = MapDef.new()
	map.id = MAP
	var res: Result = w.load_map(map, 34, mr)
	assert_bool(res.ok).override_failure_message(res.message).is_true()
	w.add_player(PLAYER, 0, &"vanguard", PlayerTable.KIND_HUMAN)
	w.add_player(MARROW, 1, &"bulwark", PlayerTable.KIND_BOT)
	_start(w, [PLAYER, MARROW])
	var d: AiDriver = AiSession.make(c, w.terrain(), Ai27Kit.MAPS + String(MAP), Rng.new(34), PackedInt32Array([0, 1]))
	assert_object(d).override_failure_message(AiSession.last_error).is_not_null()
	w.set_ai_hook(d)
	var table: PackedByteArray = AiClassTable.from_content(c)
	for s: int in w.store().ground:
		var cls: int = AiClassTable.class_of(table, w.store().def_id[s])
		if cls != AiClassTable.NONE:
			var _r: bool = d.register(w.store().id_of(s), cls)
	assert_bool(d.set_bot_script(MARROW, &"m05_marrow_dusk")).is_true()
	d.add_bot(MARROW, &"normal")
	var cb: CommanderBrain = d.bot_brain() as CommanderBrain
	cb.economy.set_sun(SUN_PERIOD_S, SUN_PHASE_DEG)
	var waves_s: Array[int] = []
	for t: int in RUN_S * HZ:
		w.step()
		var _e: Array[SimEvent] = w.drain_events()
		if cb.director.st_waves > waves_s.size():
			waves_s.append(int(float(t) / float(HZ)))
	var run: BookRun = cb.director.slot_of(MARROW).run
	print("m05 waves at %s s, outcomes %s" % [str(waves_s), str(run.outcome)])
	assert_int(cb.director.st_waves).override_failure_message("outcomes %s" % str(run.outcome)).is_equal(2)
	assert_int(waves_s[0]).is_between(840, 930)
	assert_int(waves_s[1]).is_between(870, 960)


# The start kits and the map's Ore Fields and Cold Traps.
func _start(w: SimWorld, slots: Array[int]) -> void:
	var dir: String = Ai27Kit.MAPS + String(MAP)
	var _fields: int = w.economy().harvest.fields.load_map_dir(dir)
	var _traps: int = w.economy().ice.nodes.load_map_dir(dir)
	var f: Dictionary = Ai23Kit.features(MAP)
	var nodes: Array = f["nodes"]
	var starts: Array = f["start_slots"]
	for slot: int in slots:
		var start: Dictionary = starts[slot]
		var toward: Vector3 = Vector3.ZERO
		for n: Variant in nodes:
			var nd: Dictionary = n
			var owner: int = int(float(str(nd.get("slot", -1))))
			if str(nd["kind"]) == "ore_field" and owner == slot and toward == Vector3.ZERO:
				toward = Ai23Kit._vec(nd["dir"])
		assert_bool(w.spawn_start_kit(slot, Ai23Kit._vec(start["dir"]), toward)).is_true()
	for n: Variant in nodes:
		var nd: Dictionary = n
		if str(nd["kind"]) == "cold_trap":
			w.economy().build.grid.mark_node(Sphere.cell_of(Ai23Kit._vec(nd["dir"]), Sphere.GRID_BUILD), true)
