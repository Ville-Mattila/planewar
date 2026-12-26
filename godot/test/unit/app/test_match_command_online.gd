extends GdUnitTestSuite
## timing: runaway guards only (R0 B.17 A-97)
## APP-05: the command layer online, against a real `ServerSession` over `LocalTransport`: every command has one outcome,
## shown once, and "ordered" / "Building" only after the server has had it.

const PATH: String = "user://test_command_online.cfg"
const SETTINGS: String = "user://test_command_online_settings.cfg"

var _root: BootRoot
var _rig: AppOnlineRig


func before_test() -> void:
	AppSavesBox.open("command_online")
	var _s: Error = BootPrefs.new(PATH).complete_intro(&"18_plus")
	_root = BootRoot.new()
	_root.auto_run = false
	add_child(_root)
	_root.boot.prefs = BootPrefs.new(PATH)
	_root.boot.benchmark_enabled = false
	_root.boot.settings_path = SETTINGS
	await _root.boot.run(_root)
	var _g: bool = _root.flow.start(ScreenId.MAIN_MENU, ScreenRoutes.args_for(ScreenId.MAIN_MENU, _root.boot))
	_rig = AppOnlineRig.new()
	var request: MatchRequest = MatchRequest.online(_rig.server.connect_client(), 0, PackedByteArray([1, 2, 3]), [])
	assert_bool(MatchFlow.launch(_root.flow, request)).is_true()
	for _i: int in 600:
		if _root.match_flow.host != null:
			break
		await get_tree().process_frame
	_rig.mc = _root.match_flow.host.controller as OnlineMatchController
	_rig.mc.set_process(false)
	for _i: int in 600:
		if _root.flow.current_id == ScreenId.MATCH:
			break
		await _step()
	await _step(10)
	_cmd().cursor.set_mode_hook = func(_m: Input.MouseMode) -> void: pass


func after_test() -> void:
	_root.match_flow.close()
	_root.queue_free()
	await get_tree().process_frame
	_rig = null
	App.offline_match = false
	for p: String in [PATH, SETTINGS]:
		var _e: Error = DirAccess.remove_absolute(p)
	AppSavesBox.close()


## `n` server and client ticks per frame.
func _step(frames: int = 1, ticks: int = 1) -> void:
	for _i: int in frames:
		_rig.step(ticks)
		await get_tree().process_frame


func _cmd() -> MatchCommandHost:
	return _root.match_flow.host.command


func _own(def: StringName) -> int:
	var v: SimView = _rig.mc.view()
	var ids: PackedInt32Array = v.structures().duplicate()
	ids.append_array(_cmd().picker.candidates())
	for id: int in ids:
		if v.alive(id) and v.owner(id) == 0 and v.def_id(id) == ContentDB.def_index(def):
			return id
	return 0


func _fields() -> OreFields:
	return (_rig.world.view() as LocalSimView).fields


## The camera over the first Ore Field; its screen point.
func _look_at_field() -> Vector2:
	var dir: Vector3 = _fields().dirs[0]
	_root.match_flow.host.orbit.controller.set_focus(dir, MatchHost.tangent(dir), 1200.0)
	await _step(5)
	var picker: CommandPicker = _cmd().picker
	return picker.screen_of(picker.on_terrain(dir, 0.0))


func _produce() -> void:
	_cmd().build.drawer.command_ready.emit(Command.produce(0, _own(&"shipyard"), ContentDB.def_index(&"dart"), 1))


func test_a_right_click_on_an_ore_field_harvests_online() -> void:
	var at: Vector2 = await _look_at_field()
	var harvester: int = _own(&"harvester")
	_cmd().selection.set_ids(PackedInt32Array([harvester]))
	_cmd().on_intent(Intents.ORDER_CONTEXT, {Intents.K_POS: at})
	await _step(10)
	var head: OrderSpec = _rig.world.view().order_head(harvester)
	assert_object(head).is_not_null()
	assert_int(head.kind).is_equal(OrderSpec.Kind.HARVEST_HERE)


func test_ordered_is_said_only_after_the_server_took_it_and_a_refused_one_says_why() -> void:
	var queued: String = tr(&"ui.cmd.queued").format({"name": tr(DrawerCatalog.name_key(&"dart"))})
	var bar: CommandBar = _cmd().bar
	_produce()
	assert_str(bar.toast_label.text).is_not_equal(queued)
	await _step(12)
	assert_str(bar.toast_label.text).is_equal(queued)
	assert_int(bar.refusals).is_equal(0)
	for _i: int in 8:
		_produce()
	await _step(12)
	var before: int = bar.refusals
	bar.toast_label.text = ""
	_produce()
	await _step(12)
	assert_str(bar.toast_label.text).is_equal("")
	assert_int(bar.refusals).is_equal(before + 1)
	assert_str(bar.refusal_label.text).is_equal(CommandOrders.refusal(CommandResult.Code.REJECTED_INVALID_ORDER))   # queue full


func test_every_refused_order_of_a_burst_is_told() -> void:
	var at: Vector2 = await _look_at_field()
	_cmd().selection.set_ids(PackedInt32Array([_own(&"harvester")]))
	for i: int in 12:
		_cmd().on_intent(Intents.ORDER_CONTEXT, {Intents.K_POS: at + Vector2(float(i) * 4.0, 60.0), Intents.K_ADD: true})
		await _step(1)
	await _step(12)
	var refused: int = _rig.session.commands_rejected
	assert_int(refused).is_greater(0)
	assert_int(_cmd().bar.refusals).is_equal(refused)
	assert_str(_cmd().bar.refusal_label.text).contains(CommandOrders.refusal(CommandResult.Code.REJECTED_CAP))
	assert_int(_cmd().orders.sent).is_equal(12 - refused)


func _place_on_core() -> void:
	var build: CommandBuild = _cmd().build
	build.arm(&"pad")
	build.placement.machine.state = PlacementMachine.State.POSITIONING
	build.placement.move_to(Sphere.cell_of(_rig.mc.view().pos(_own(&"core")), Sphere.GRID_BUILD))
	assert_bool(build.placement.confirm()).is_true()


func test_a_refused_build_is_not_lost_in_a_frame_of_several_ticks() -> void:
	_place_on_core()
	await _step(4, 4)
	assert_int(_cmd().build.placement.machine.state).is_equal(PlacementMachine.State.POSITIONING)
	assert_int(_cmd().bar.refusals).is_equal(1)
	assert_str(_cmd().bar.toast_label.text).not_contains(tr(DrawerCatalog.name_key(&"pad")))


func test_an_accepted_build_closes_the_ghost_only_once_the_server_has_it() -> void:
	var cell: int = _rig.free_cell(ContentDB.def_index(&"pad"))
	assert_int(cell).is_greater_equal(0)
	var build: CommandBuild = _cmd().build
	build.arm(&"pad")
	build.placement.machine.state = PlacementMachine.State.POSITIONING
	build.placement.move_to(cell)
	assert_bool(build.placement.confirm()).is_true()
	assert_int(build.placement.machine.state).is_equal(PlacementMachine.State.SENT)
	await _step(12)
	assert_int(build.placement.machine.state).is_equal(PlacementMachine.State.IDLE)
	assert_str(_cmd().bar.toast_label.text).contains(tr(DrawerCatalog.name_key(&"pad")))
	assert_int(_cmd().bar.refusals).is_equal(0)


func test_a_silent_server_is_no_answer_and_the_ghost_stays() -> void:
	_place_on_core()
	for _i: int in 110:
		_rig.mc.tick_once()
		await get_tree().process_frame
	assert_str(_cmd().bar.refusal_label.text).is_equal(tr(&"ui.cmd.no_answer"))
	assert_int(_cmd().build.placement.machine.state).is_equal(PlacementMachine.State.POSITIONING)


func test_the_online_ghost_offers_to_send_not_to_build() -> void:
	var build: CommandBuild = _cmd().build
	build.arm(&"pad")
	build.placement.machine.state = PlacementMachine.State.POSITIONING
	build.placement.move_to(_rig.free_cell(ContentDB.def_index(&"pad")))
	assert_str(build.ghost_text()).is_equal(tr(&"ui.cmd.place.try"))
