class_name AppOnlineRig extends RefCounted
## APP-02 test helper: a real ServerSession over LocalTransport (tiny_test, one human seat and one bot) and an
## `OnlineMatchController` joined to it, on one LocalClock. `step` = one server tick then one client tick.

var content: ContentSet = Ai16Kit.content()
var clock: LocalClock = LocalClock.new()
var server: LocalTransport = LocalTransport.new_server(clock)
var session: ServerSession
var world: SimWorld
var mc: OnlineMatchController


static func setup_tiny() -> MatchSetup:
	var s: MatchSetup = MatchSetup.new()
	s.map_id = &"tiny_test"
	s.seed_value = 7
	var _a: MatchSetup = s.add(MatchSlot.make(0, 0, &"vanguard", PlayerTable.KIND_HUMAN))
	var _b: MatchSetup = s.add(MatchSlot.make(1, 1, &"vanguard", PlayerTable.KIND_BOT, &"easy"))
	return s


## Three teams on Cradle: a team can be out while the match goes on.
static func setup_three() -> MatchSetup:
	var s: MatchSetup = setup_tiny()
	s.map_id = &"cradle"      # tiny_test has two start slots only
	var _c: MatchSetup = s.add(MatchSlot.make(2, 2, &"vanguard", PlayerTable.KIND_BOT, &"easy"))
	return s


func _init(p_setup: MatchSetup = null) -> void:
	var setup: MatchSetup = p_setup if p_setup != null else setup_tiny()
	world = MatchWorldBuilder.build_world(setup, content, true)
	var driver: AiDriver = MatchWorldBuilder.make_driver(setup, content, world)
	MatchWorldBuilder.register_kit_units(world, driver)
	session = ServerSession.new(world, content, driver)
	session.map_id = String(setup.map_id)
	session.add_human_seat(0, 0)
	for k: int in range(1, setup.slots.size()):
		session.add_bot(setup.slots[k].slot, &"easy")
	session.add_transport(server)


## Creates the controller (the caller owns and frees it) and joins with `token`.
func join(token: PackedByteArray = PackedByteArray([1, 2, 3])) -> OnlineMatchController:
	mc = OnlineMatchController.new()
	var res: Result = mc.join(content, server.connect_client(), 0, token)
	assert(res.ok, res.message)
	return mc


func step(n: int = 1) -> void:
	for _i: int in n:
		clock.advance_tick()
		session.tick()
		mc.tick_once()


## Steps until the client plays and its view holds a structure; false on timeout.
func play(max_steps: int = 90) -> bool:
	for _i: int in max_steps:
		step()
		if mc.is_running() and not mc.view().structures().is_empty():
			return true
	return false


## A Dart of slot 0 flying at 400 m beside the Core, spawned on the server; its EntityId once the client sees it, else 0.
func spawn_dart(max_steps: int = 30) -> int:
	var core: Vector3 = world.view().pos(world.view().structures()[0])
	var dir: Vector3 = core.normalized()
	var dart: int = content.entity_index[&"dart"]
	var sd: ShipDef = content.ships[dart - DefRanges.SHIP_BASE]
	var fwd: Vector3 = dir.cross(Vector3.UP).normalized()
	var before: PackedInt32Array = world.view().ships()
	var r: CommandResult = world.apply_command(CommandPayload.debug_spawn(0, dart, 0, 0, dir * (Sphere.PLANET_RADIUS + 400.0),
			fwd * sd.v_cruise, fwd))
	assert(r.code == CommandResult.Code.ACCEPTED)
	for _i: int in max_steps:
		step()
		for id: int in world.view().ships():
			if not before.has(id) and mc.view().alive(id):
				return id
	return 0


## A buildable cell near the Core for `def_id`, -1 when none within `tries`.
func free_cell(def_id: int, tries: int = 4000) -> int:
	var v: SimView = world.view()
	var core: Vector3 = v.pos(v.structures()[0]).normalized()
	var side: Vector3 = core.cross(Vector3.UP).normalized()
	var up: Vector3 = side.cross(core).normalized()
	for k: int in tries:
		var ang: float = float(k) * 2.399963
		var rad: float = 0.008 + float(k) * 0.000015
		var dir: Vector3 = (core + (side * cos(ang) + up * sin(ang)) * rad).normalized()
		var cell: int = Sphere.cell_of(dir, Sphere.GRID_BUILD)
		if world.economy().build.can_place(0, def_id, cell, 0) == Build.Reject.OK:
			return cell
	return -1
