class_name MatchCommandHost extends Node
## APP-05: commanding in the running match (06 s3.3, s7.2-s7.6): selection and orders, control groups, the production
## drawer and placement, POSSESS / release, the order menu, the resource bar, the situational HUD parts, mouse capture and
## the Esc / BACK order. Mounted by `MatchHost` for every match, offline and online. Everything goes out as Commands through
## `MatchController.submit` / `possess`; the input lane's context flags are kept current here. Contract: command/MODULE.md.

signal pause_requested                    ## BACK with nothing open: the MATCH screen pauses

const HUD_S: float = 0.25                 ## resource bar, selection panel, hint at 4 Hz

var host: MatchHost = null
var controller: MatchController = null
var content: ContentSet = null
var selecting: CommandSelection = CommandSelection.new()
var selection: SelectionSet = selecting.selected
var picker: CommandPicker = CommandPicker.new()
var orders: CommandOrders = null
var overlay: CommandOverlay = null
var radial: CommandRadial = null
var build: CommandBuild = null
var bar: CommandBar = null
var cursor: CommandCursor = null
var combat: CommandCombatHud = null
var follow: bool = false
var spectating_hook: Callable = Callable()   ## test seam: Callable() -> bool in place of the controller's flag
var outcomes: CommandOutcomes = CommandOutcomes.new()
var focus: CommandFocus = CommandFocus.new()

var _since_hud: float = HUD_S
var _last_mode: InputRouter.Mode = InputRouter.Mode.MENU
var _following: bool = false
var _flown: int = 0                      ## the unit possessed last, selected again on release
var _shift: bool = false


func bind(p_host: MatchHost) -> void:
	host = p_host
	controller = host.controller
	content = host.content
	picker.bind(controller, host.camera)
	orders = CommandOrders.new()
	orders.controller = controller
	orders.picker = picker
	orders.say = say
	orders.outcomes = outcomes
	outcomes.bind(controller)
	outcomes.refuse = refuse
	focus.cmd = self
	var root: HudRoot = host.hud_root
	overlay = CommandOverlay.new()
	host.add_hud_layer(overlay, true)
	build = CommandBuild.new()
	build.say = say
	build.outcomes = outcomes
	add_child(build)
	combat = CommandCombatHud.new()
	add_child(combat)
	combat.bind(controller, picker, content, root, host.rig.names)
	build.bind(controller, picker, host.rig, root)
	build.allowed_defs = CommandContext.allowed_defs_of(controller)
	radial = CommandRadial.new()
	host.add_hud_layer(radial)
	bar = CommandBar.new()
	root.add_child(bar)
	cursor = CommandCursor.new()
	cursor.controller = controller
	add_child(cursor)
	overlay.picker = picker
	overlay.selection = selection
	overlay.build = build
	overlay.orders = orders
	selecting.picker = picker
	selecting.overlay = overlay
	selecting.rig = host.rig
	selecting.say = say
	ScreenKit.on(controller.router.intent, on_intent)
	ScreenKit.on(controller.possession_changed, _on_possession)
	ScreenKit.on(controller.ticked, _on_ticked)
	ScreenKit.on(radial.chosen, _on_radial)
	ScreenKit.on(bar.possess_pressed, func() -> void: _possess(Vector2.INF))
	ScreenKit.on(bar.orders_pressed, func() -> void: _open_radial(bar.orders_button.get_global_rect().get_center() + Vector2(0.0, -110.0)))
	ScreenKit.on(bar.clear_pressed, selection.clear)
	ScreenKit.on(host.ui_host.toast, say)
	ScreenKit.on(selection.changed, _on_selection)
	root.move_child(host.ui_host.roster_panel, -1)   # the Roster lies over the drawer and the bar


## A line on the screen (refusals, news).
func say(text: String) -> void:
	if bar != null and bar.is_node_ready():
		bar.say(text)


## Why a command did not happen.
func refuse(text: String) -> void:
	if bar != null and bar.is_node_ready():
		bar.refuse(text)


## Watching only: selection may stay, nothing is commanded or offered.
func spectating() -> bool:
	if spectating_hook.is_valid():
		return spectating_hook.call()
	return CommandContext.spectating(controller)


## True while the player commands (RTS): intents here act only then.
func commanding() -> bool:
	return controller != null and controller.is_running() and controller.router.current_mode() == InputRouter.Mode.RTS


# --- intents ----------------------------------------------------------------------------------------------------------

func on_intent(kind: StringName, payload: Dictionary) -> void:
	if not commanding() or (spectating() and not CommandFocus.WATCHING.has(kind)):
		return
	var pos: Vector2 = _vec(payload, Intents.K_POS)
	var add: bool = payload.get(Intents.K_ADD, false) == true
	var on: bool = payload.get(Intents.K_ON, true) == true
	var open: bool = payload.get(Intents.K_OPEN, false) == true
	var slot: int = payload.get(Intents.K_SLOT, -1)
	var rect: Rect2 = payload.get(Intents.K_RECT, Rect2())
	var radius: float = payload.get(Intents.K_RADIUS, 0.0)
	var steps: int = payload.get(Intents.K_STEPS, 1)
	var index: int = payload.get(Intents.K_INDEX, -1)
	if radial.is_open and (kind == Intents.SELECT or kind == Intents.ORDER_CONTEXT):
		_click_radial(pos)
		return
	match kind:
		Intents.SELECT:
			selecting.click(pos, add)
		Intents.SELECT_BOX:
			selecting.box(rect, add, on)
		Intents.SELECT_PAINT:
			selecting.paint(_vec(payload, Intents.K_CENTER), radius, on)
		Intents.SELECT_SAME:
			selecting.same(pos, get_viewport().get_visible_rect())
		Intents.DESELECT:
			focus.deselect()
		Intents.ORDER_CONTEXT:
			_order(pos, add)
		Intents.ORDER_MENU:
			_order_menu(pos, open)
		Intents.ORDER:
			_toggle_follow()
		Intents.POSSESS:
			if payload.has(Intents.K_POS):
				_possess(pos)
		Intents.DRAWER:
			build.on_drawer(payload)
		Intents.BUILD_MOVE:
			build.move_to(pos)
		Intents.BUILD_ROTATE:
			build.rotate_by(steps)
		Intents.BUILD_CONFIRM:
			build.confirm(pos, _shift)
		Intents.BUILD_CANCEL:
			build.cancel()
		Intents.GROUP_SELECT:
			selecting.recall(slot, false)
		Intents.GROUP_JUMP:
			selecting.recall(slot, true)
		Intents.GROUP_ASSIGN:
			selecting.assign(slot)
		Intents.PING:
			_ping(pos)
		Intents.PING_WHEEL:
			if not open:
				_ping(pos)
		Intents.JUMP_ALERT:
			_jump_alert(index)
		Intents.BACK:
			_back()
		Intents.CAM_PAN_GRAB, Intents.CAM_PAN_VEL:
			# the stick let go sends a zero vector, and an order menu's stick is not a pan: neither ends Follow
			if host.orbit.takes_pan() and (kind == Intents.CAM_PAN_GRAB or _vec(payload, Intents.K_VEL) != Vector2.ZERO):
				follow = false


func _vec(payload: Dictionary, key: StringName) -> Vector2:
	var v: Variant = payload.get(key, Vector2.ZERO)
	return v if v is Vector2 else Vector2.ZERO


# --- orders -----------------------------------------------------------------------------------------------------------

func _order(pos: Vector2, queue: bool) -> void:
	if selection.size() == 0:
		say(tr(&"ui.cmd.select_first"))
		return
	if orders.context(selection.ids(), pos, queue):
		var at: Vector3 = picker.ground_at(pos)
		if at != Vector3.ZERO:
			overlay.ping(at)


func _order_menu(pos: Vector2, open: bool) -> void:
	if open:
		if selection.size() == 0:
			say(tr(&"ui.cmd.select_first"))
		else:
			_open_radial(pos)
		return
	if not radial.is_open:
		return
	var stick: Vector2 = Vector2.ZERO
	var at: Vector2 = get_viewport().get_mouse_position()
	if controller.router.input_class() == InputClass.Kind.GAMEPAD:
		for pad: int in Input.get_connected_joypads():
			stick += Vector2(Input.get_joy_axis(pad, JOY_AXIS_LEFT_X), Input.get_joy_axis(pad, JOY_AXIS_LEFT_Y))
		at = radial.at
	var item: StringName = radial.item_at(at, stick)
	if item != &"":
		radial.choose(item)


## The menu keeps the ground under it: the point is remembered and the stick no longer pans.
func _open_radial(pos: Vector2) -> void:
	radial.ground = picker.ground_at(pos)
	radial.pad = controller.router.input_class() == InputClass.Kind.GAMEPAD
	radial.open(pos)
	host.orbit.pan_held = true


func _click_radial(pos: Vector2) -> void:
	var item: StringName = radial.item_at(pos)
	if item != &"":
		radial.choose(item)
	else:
		radial.close()


func _on_radial(item: StringName) -> void:
	match item:
		&"move":
			_order(picker.screen_of(radial.ground) if radial.ground != Vector3.ZERO else radial.at, false)
		&"hold":
			var _h: bool = orders.hold(selection.ids())
		&"return":
			var _r: bool = orders.return_home(selection.ids())
		&"follow":
			_toggle_follow()


func _on_selection() -> void:
	_since_hud = HUD_S
	if selection.size() == 0:
		follow = false
		radial.close()


func _toggle_follow() -> void:
	follow = not follow and selection.size() > 0
	say(tr(&"ui.cmd.follow_on" if follow else &"ui.cmd.follow_off"))


func _ping(pos: Vector2) -> void:
	var at: Vector3 = picker.ground_at(pos)
	if at != Vector3.ZERO:
		overlay.ping(at)
		say(tr(&"ui.cmd.ping"))


func _jump_alert(index: int) -> void:
	var feed: AlertFeed = host.ui_host.feed_view.feed
	var rows: Array[AlertItem] = feed.rows(host.ui_host.now_s, feed.items.size())
	var i: int = maxi(index, 0)
	if i < rows.size():
		host.ui_host.on_jump(rows[i])
	else:
		say(tr(&"ui.cmd.no_alerts"))


# --- possess ----------------------------------------------------------------------------------------------------------

## R / Y / the button: the one selected unit, else the entity under `pos` (06 s3.3).
func _possess(pos: Vector2) -> void:
	var v: SimView = controller.view()
	var id: int = selection.ids()[0] if selection.size() == 1 else 0
	if id == 0 or v.team(id) != picker.team():
		id = picker.pick(pos) if pos != Vector2.INF else 0
	if id == 0 or v.team(id) != picker.team():
		say(tr(&"ui.cmd.possess_none"))
		return
	var _r: CommandResult = controller.possess(id)


func _on_possession(id: int) -> void:
	radial.close()
	overlay.box_on = false
	overlay.paint_radius = 0.0
	build.cancel()
	if id != 0:
		_flown = id
		build.release_focus()
		follow = false
		say(CommandContext.words(controller, "ui.cmd.flying").format({"name": selecting.entity_name(id)}))
	elif _flown != 0 and controller.view().alive(_flown):
		selection.set_ids(PackedInt32Array([_flown]))
		_flown = 0
	_since_hud = HUD_S


# --- Esc / BACK -------------------------------------------------------------------------------------------------------

## Closes the topmost thing the player opened; false when nothing is open (then Back means pause).
func close_top() -> bool:
	return focus.close_top()


func overlay_open() -> bool:
	return focus.overlay_open()


## The router's BACK (pad B with nothing to take, Esc on the drawer): close something, else open the pause menu.
func _back() -> void:
	if not focus.close_top():
		pause_requested.emit()


# --- frame ------------------------------------------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	var k: InputEventWithModifiers = event as InputEventWithModifiers
	if k != null:
		_shift = k.shift_pressed


## A dropped press sends no end event (focus loss, mode change): close what it was drawing.
func _drop_gestures() -> void:
	radial.close()
	overlay.box_on = false
	overlay.paint_radius = 0.0


func _notification(what: int) -> void:
	if (what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT) and overlay != null:
		_drop_gestures()


func _process(delta: float) -> void:
	if controller == null or not controller.is_running():
		return
	focus.sync_menu()
	var mode: InputRouter.Mode = controller.router.current_mode()
	if mode != _last_mode:
		_last_mode = mode
		_drop_gestures()
		_since_hud = HUD_S
	var rts: bool = mode == InputRouter.Mode.RTS
	controller.router.rts_mapper.viewport_size = get_viewport().get_visible_rect().size
	var flags: RtsActionMapper = controller.router.rts_actions
	flags.placement_armed = build.is_placing()
	flags.drawer_focused = build.has_focus()
	flags.has_selection = selection.size() > 0 and controller.possessed_id == 0
	var holder: CommandFocus.Holder = focus.holder()
	host.orbit.pan_held = holder == CommandFocus.Holder.MENU or holder == CommandFocus.Holder.DRAWER
	overlay.marks = controller.possessed_id == 0   # nothing of the command view is drawn over the flown ship
	var watching: bool = spectating()
	if watching:
		radial.close()
		build.cancel()
	build.allowed = not watching and controller.possessed_id == 0 and not controller.is_paused() and not overlay_open()
	cursor.allowed = not controller.is_paused() and not overlay_open()
	overlay.reticle = rts and controller.router.input_class() == InputClass.Kind.GAMEPAD
	var following: bool = follow and rts and selection.size() > 0
	if following:
		host.orbit.follow(selecting.centroid().normalized(), true)
	elif _following:
		host.orbit.follow(Vector3.RIGHT, false)   # only what this host switched on
	_following = following
	bar.set_command_shown(controller.possessed_id == 0)
	bar.set_economy_shown(not watching)
	_since_hud += delta
	if _since_hud >= HUD_S:
		_since_hud = 0.0
		bar.refresh(self)


func _on_ticked(_tick: int) -> void:
	if selection.size() > 0:
		var v: SimView = controller.view()
		selection.prune(v.alive)
	for e: SimEvent in controller.events():
		if e.kind == SimEvent.Kind.SPAWN and controller.view().alive(e.a) and controller.view().owner(e.a) == controller.local_slot() \
				and DefRanges.kind_of(controller.view().def_id(e.a)) != DefRanges.K_STRUCTURE and e.tick > 1:
			say(CommandContext.words(controller, "ui.cmd.unit_ready").format({"name": selecting.entity_name(e.a)}))
