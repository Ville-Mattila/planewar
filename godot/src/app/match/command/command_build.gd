class_name CommandBuild extends Node
## APP-05 (06 s7.3, s7.5): the production drawer of the match and the placement of the structure it armed. Refreshes the
## drawer at 4 Hz, submits its Commands, drives `PlacementController` from the BUILD_* intents and feeds it the camera.
## Validity: offline `Build.can_place` of the local world, online the client-side rules only.

const DRAWER_SCENE: String = "res://scenes/ui/production_drawer.tscn"
const REFRESH_S: float = 0.25
const ARM_SLACK_M: float = 1.0
const MARGIN_DU: float = 8.0

var controller: MatchController = null
var picker: CommandPicker = null
var rig: CameraRig = null
var say: Callable = Callable()
var outcomes: CommandOutcomes = null
var drawer: ProductionDrawer = null
var handle: Button = null              ## opens / closes the drawer
var placement: PlacementController = PlacementController.new()
var open: bool = false
var allowed: bool = true               ## false while possessing, paused or ended (the host)
var allowed_defs: PackedStringArray = []   ## what a mission lets the player build (empty = all)
var cursor: Vector2 = Vector2.INF      ## the screen point the ghost follows

var _root: HudRoot = null
var _since: float = REFRESH_S
var _ctx: DrawerContext = DrawerContext.new()
var _explicit: bool = false            ## the player opened it (BACK closes it first)


func bind(p_controller: MatchController, p_picker: CommandPicker, p_rig: CameraRig, root: HudRoot) -> void:
	controller = p_controller
	picker = p_picker
	rig = p_rig
	_root = root
	drawer = (load(DRAWER_SCENE) as PackedScene).instantiate() as ProductionDrawer
	root.add_child(drawer)
	drawer.mouse_filter = Control.MOUSE_FILTER_STOP      # a click on its background is not a click on the world
	drawer.visible = false
	handle = ScreenKit.button(tr(&"ui.cmd.drawer.open"))
	handle.focus_mode = Control.FOCUS_NONE
	root.add_child(handle)
	ScreenKit.on(handle.pressed, _on_handle)
	ScreenKit.on(drawer.command_ready, _on_command)
	ScreenKit.on(drawer.build_armed, arm)
	placement.setup(controller.local_slot(), _can_place)
	ScreenKit.on(placement.command_ready, _on_build)
	ScreenKit.on(placement.toast, _on_toast)
	ScreenKit.on(placement.validity_flipped, _on_flip)
	ScreenKit.on(root.profile_changed, _on_profile)
	ScreenKit.on(root.resized, _layout)
	_on_profile(root.profile)
	open = root.profile == UiScale.Profile.REGULAR


func _context() -> DrawerContext:
	var ctx: DrawerContext = CommandContext.from_view(controller.view(), controller.local_slot())
	ctx.allowed_defs = allowed_defs
	return ctx


func is_placing() -> bool:
	return placement.machine.is_active()


## True while a keyboard or pad focus sits on a drawer control.
func has_focus() -> bool:
	if not drawer.is_visible_in_tree():
		return false
	var owner: Control = drawer.get_viewport().gui_get_focus_owner()
	return owner != null and drawer.is_ancestor_of(owner)


func release_focus() -> void:
	if has_focus():
		drawer.get_viewport().gui_get_focus_owner().release_focus()


func toggle() -> void:
	open = not open
	_explicit = open
	if not open:
		release_focus()
	_since = REFRESH_S


## DRAWER intent: {index} opens that tab (B / N; the open tab closes it), {steps} moves tabs, neither focuses (pad LB).
func on_drawer(payload: Dictionary) -> void:
	if not allowed:
		return
	if payload.has(Intents.K_INDEX):
		var units: bool = payload.get(Intents.K_INDEX, 0) == 1
		if open and drawer.units_tab == units and not has_focus():
			toggle()
			return
		_show_tab(units)
		return
	if payload.has(Intents.K_STEPS):
		_show_tab(not drawer.units_tab)
		drawer.focus_first.call_deferred()
		return
	_show_tab(drawer.units_tab)
	_set_focusable(true)
	drawer.focus_first.call_deferred()


## BACK / Esc on the drawer: leaves its focus or detail, then closes a drawer the player opened. False = nothing to do.
func back() -> bool:
	if not drawer.visible:
		return false
	if has_focus():
		release_focus()
		return true
	if _explicit:
		toggle()
		return true
	return false


func arm(def_id: StringName) -> void:
	_ctx = _context()
	release_focus()
	placement.arm(def_id, _ctx)
	if not placement.machine.is_active():
		return
	controller.router.rts_actions.placement_armed = true
	if controller.router.input_class() == InputClass.Kind.GAMEPAD:
		cursor = drawer.get_viewport_rect().size * 0.5
	else:
		cursor = Vector2.INF
	controller.router.intent.emit(Intents.BUILD_ARM, {Intents.K_DEF_ID: ContentDB.def_index(def_id)})   # camera dive
	_tell(CommandContext.words(controller, "ui.cmd.place.how"))


## BUILD_MOVE / BUILD_CONFIRM positions.
func move_to(pos: Vector2) -> void:
	cursor = pos
	var ground: Vector3 = picker.ground_at(pos)
	if ground != Vector3.ZERO:
		placement.move_to(Sphere.cell_of(ground, Sphere.GRID_BUILD))


func rotate_by(steps: int) -> void:
	placement.rotate_by(steps)


func confirm(pos: Vector2, keep: bool) -> void:
	move_to(pos)
	placement.set_repeat(keep)
	if not placement.confirm() and placement.machine.state == PlacementMachine.State.POSITIONING:
		_on_toast(placement.reason_key(), placement.reason_args(_facts()))
	elif placement.machine.state == PlacementMachine.State.ARMED:
		_tell(TranslationServer.translate(&"ui.cmd.place.too_high"))


func cancel() -> void:
	placement.cancel()


func _process(delta: float) -> void:
	if controller == null or not controller.is_running():
		return
	var shown: bool = allowed and open and not is_placing()
	if shown != drawer.visible:
		drawer.visible = shown
		_since = REFRESH_S
		if not shown:
			release_focus()
	handle.visible = allowed
	if is_placing():
		handle.text = tr(&"ui.cmd.drawer.cancel")   # the one way out a touch player can see
	else:
		handle.text = CommandContext.words(controller, "ui.cmd.drawer.close" if drawer.visible else "ui.cmd.drawer.open")
	_set_focusable(controller.router.input_class() == InputClass.Kind.GAMEPAD)
	_since += delta
	if _since >= REFRESH_S:
		_since = 0.0
		_refresh()
	if is_placing():
		_step_ghost()


func _refresh() -> void:
	if not drawer.visible and not is_placing():
		return
	_ctx = _context()
	if drawer.visible:
		drawer.refresh(controller.view(), _ctx, focus_point())
		_layout()
	if is_placing():
		placement.set_facts(_facts())
		placement.revalidate(_ctx)


func _on_handle() -> void:
	if is_placing():
		cancel()
	else:
		toggle()


## The line over the ghost. Online only the client's rules are known, so it offers to send, not to build.
func ghost_text() -> String:
	if placement.show_pending():
		return tr(&"ui.cmd.place.pending")
	if not placement.is_valid():
		return reason_line()
	var online: bool = controller is OnlineMatchController
	return CommandContext.words(controller, "ui.cmd.place.try" if online else "ui.cmd.place.ok")


## The translated reason of the ghost now.
func reason_line() -> String:
	var f: Dictionary = _facts()
	return PlacementRules.reason(placement.reject, f)


## The camera's ground point (factory choice, ghost start).
func focus_point() -> Vector3:
	return rig.orbit.controller.d_f * Sphere.PLANET_RADIUS


func _step_ghost() -> void:
	var before: PlacementMachine.State = placement.machine.state
	# The dive ends a float hair off 1,200 m, on either side: allow a metre.
	placement.set_camera(rig.orbit.controller.altitude() - ARM_SLACK_M, Sphere.cell_of(rig.orbit.controller.d_f, Sphere.GRID_BUILD))
	if before == PlacementMachine.State.ARMED and placement.machine.state == PlacementMachine.State.POSITIONING \
			and cursor != Vector2.INF:
		move_to(cursor)


func _layout() -> void:
	var size: Vector2 = DrawerLayout.size_du(drawer.profile)
	var side: float = CommandContext.side_reserve_du(controller)   # a mission's objective panel
	var right: float = _root.size.x - (side + MARGIN_DU if side > 0.0 else 0.0)
	drawer.position = Vector2(right - size.x, DrawerLayout.top_du(drawer.profile) + MARGIN_DU)
	handle.reset_size()
	var x: float = (drawer.position.x - handle.size.x - MARGIN_DU) if drawer.visible else right - handle.size.x
	handle.position = Vector2(x, drawer.position.y)


func _on_profile(p: UiScale.Profile) -> void:
	drawer.set_profile(p)
	_layout()


func _show_tab(units: bool) -> void:
	if not open:
		open = true
		_explicit = true
	drawer.units_tab = units
	drawer.visible = allowed and not is_placing()
	_since = 0.0
	_ctx = _context()
	drawer.refresh(controller.view(), _ctx, focus_point())
	_layout()


## Focus only for a gamepad: a clicked button must not keep Space, Enter and the arrows (06 s3.4).
func _set_focusable(on: bool) -> void:
	var mode: Control.FocusMode = Control.FOCUS_ALL if on else Control.FOCUS_NONE
	for child: Node in drawer.get_children():
		var b: Button = child as Button
		if b != null and b.focus_mode != mode:
			b.focus_mode = mode


func _on_command(cmd: Command) -> void:
	_since = REFRESH_S
	var noted: Callable = Callable()
	if cmd.kind == Command.Kind.PRODUCE:
		var unit: StringName = DrawerCatalog.name_key(CommandOrders.def_name(cmd.payload.decode_u16(0)))
		noted = func() -> void:
			_tell(TranslationServer.translate(&"ui.cmd.queued").format({"name": TranslationServer.translate(unit)}))
	var _s: bool = outcomes.submit(cmd, noted)


## The ghost waits ("Sending") until the outcome: accepted closes it, a refusal or no answer leaves it up.
func _on_build(cmd: Command) -> void:
	var building: StringName = DrawerCatalog.name_key(placement.machine.def_id)
	var _s: bool = outcomes.submit(cmd, func() -> void:
		placement.on_result(CommandResult.new())
		_tell(TranslationServer.translate(&"ui.cmd.building").format({"name": TranslationServer.translate(building)})),
		_on_build_failed)


func _on_build_failed(r: CommandResult) -> void:
	if r == null:
		var _a: bool = placement.machine.result(false)
	else:
		placement.on_result(r)


func _can_place(def: int, cell: int, rotation: int) -> int:
	var local: LocalSimView = controller.view() as LocalSimView
	if local == null or local.build == null:
		return PlacementRules.OK
	return int(local.build.can_place(controller.local_slot(), def, cell, rotation))


## Numbers of the reason line: the ghost's slope and the missing prerequisite.
func _facts() -> Dictionary:
	var out: Dictionary = {}
	var local: LocalSimView = controller.view() as LocalSimView
	if local != null and local.build != null and placement.machine.cell >= 0:
		out["deg"] = roundi(local.build.grid.slope_deg(placement.machine.cell))
	var t: TileInfo = DrawerModel.tile(controller.view(), _ctx, placement.machine.def_id)
	if t.need != &"":
		out["need"] = t.need
	return out


func _on_toast(key: StringName, args: Dictionary) -> void:
	if args.has("need"):
		var name_key: String = args["need"]
		args["need"] = TranslationServer.translate(StringName(name_key))
	outcomes.refuse.call(TranslationServer.translate(key).format(args))


func _on_flip(_valid: bool) -> void:
	if controller.router.input_class() == InputClass.Kind.TOUCH:
		Input.vibrate_handheld(PlacementRules.haptic_ms())


func _tell(text: String) -> void:
	if say.is_valid():
		say.call(text)
