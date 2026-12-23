extends GdUnitTestSuite
## UX-36: MissionRuntime objective states drive the prompter; "dock (auto or manual)" accepts both landings.

const M1: StringName = &"m01_landfall"


func _runtime(view: ScriptedSimView) -> MissionRuntime:
	var rows: Array = OnboardingBeats.objectives(M1).filter(
			func(r: Dictionary) -> bool: return r["id"] in ["o_take_off", "o_dock", "opt_manual_land"])
	var def: MissionDef = MissionDef.from_dict({"id": String(M1), "map": "cradle", "player_slot": 0, "teams": [[0]],
			"objectives": rows, "fail": []})
	view.add(1, 0, 0, 0)
	return MissionRuntime.new(def, MissionSinkSpy.new())


func _event(kind: SimEvent.Kind, extra: PackedByteArray = PackedByteArray()) -> SimEvent:
	var e: SimEvent = SimEvent.new()
	e.kind = kind
	e.a = 1
	e.extra = extra
	return e


func _run(flags: int) -> Array:
	var view: ScriptedSimView = ScriptedSimView.new()
	var rt: MissionRuntime = _runtime(view)
	var log: FunnelLog = FunnelLog.new()
	log.permitted = true
	var p: OnboardingPrompter = OnboardingPrompter.new(M1, log, InputClass.Kind.TOUCH)
	p.start()
	view.now = 30
	rt.on_tick(view, [_event(SimEvent.Kind.LAUNCHED)] as Array[SimEvent])
	OnboardingBridge.sync(p, rt.objective_states(), rt.result())
	assert_str(String(p.current().id)).is_equal("climb")
	rt.on_tick(view, [_event(SimEvent.Kind.LANDING, PackedByteArray([4, 50, flags]))] as Array[SimEvent])
	OnboardingBridge.sync(p, rt.objective_states(), rt.result())
	return [rt, p, log]


func test_auto_and_manual_dock_both_complete_the_mission_and_the_funnel() -> void:
	for flags: int in [0, 1]:
		var made: Array = _run(flags)
		var rt: MissionRuntime = made[0]
		assert_int(rt.result()).is_equal(MissionRuntime.Result.WON)
		assert_object((made[1] as OnboardingPrompter).current()).is_null()
		var last: Dictionary = (made[2] as FunnelLog).events().back()
		assert_str(str(last["result"])).is_equal("completed")
