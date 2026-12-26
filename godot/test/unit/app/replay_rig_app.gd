class_name AppReplayRig extends RefCounted
## UX-42 test helper: plays an offline match on tiny_test and records it to a `.pwr`, keeping the live positions of
## chosen ticks to compare the viewer against.

static var PATH: String = "user://test_replay_viewer_%d.pwr" % OS.get_process_id()

var mc: MatchController = null
var content: ContentSet = null
var ticks: int = 0
var ships: Dictionary = {}          ## tick -> {entity id -> position}
var possessed: int = 0              ## the Dart slot 0 flew from tick 30 on


func record(host: Node, length: int) -> void:
	content = Ai16Kit.content()
	ticks = length
	mc = MatchController.new()
	host.add_child(mc)
	var _s: Result = mc.start(AppOnlineRig.setup_tiny(), content, true)
	var writer: ReplayWriter = ReplayWriter.new()
	var h: ReplayHeader = ReplayHeader.new()
	h.content_hash = content.content_hash
	h.map_id = "tiny_test"
	h.map_hash = mc.terrain().map_hash.hex_decode()
	h.started_unix = 1760000000
	h.tick_rate = content.rules.tick_hz
	for slot: int in mc.session().match_slots():
		var ps: PlayerStateView = mc.view().player_state(slot)
		h.add_player(slot, ps.team, ps.kind, mc.session().doctrine_index(slot), 0, PackedByteArray(), "Pilot %d" % slot)
	var _o: int = writer.open_file(PATH, h)
	mc.session().replay = writer
	_spawn(0)
	_spawn(1)
	for t: int in length:
		if mc.tick() == 30:
			possessed = own_dart()
			var _p: CommandResult = mc.possess(possessed)
		mc.tick_once()
		if mc.tick() % 100 == 0:
			var at: Dictionary = {}
			for id: int in mc.view().ships():
				at[id] = mc.view().pos(id)
			ships[mc.tick()] = at
	var _f: PackedByteArray = writer.finish(PackedByteArray([1]), mc.tick())
	mc.session().replay = null


## A Dart of `team` (slot == team) flying 400 m over that team's Core.
func _spawn(team: int) -> void:
	var v: SimView = mc.view()
	var at: Vector3 = Vector3.ZERO
	for id: int in mc.world().view().structures():
		if v.team(id) == team or mc.world().view().team(id) == team:
			at = mc.world().view().pos(id)
			break
	var dir: Vector3 = at.normalized()
	var dart: int = content.entity_index[&"dart"]
	var sd: ShipDef = content.ships[dart - DefRanges.SHIP_BASE]
	var fwd: Vector3 = dir.cross(Vector3.UP).normalized()
	var r: CommandResult = mc.world().apply_command(CommandPayload.debug_spawn(0, dart, team, team,
			dir * (Sphere.PLANET_RADIUS + 400.0), fwd * sd.v_cruise, fwd))
	assert(r.code == CommandResult.Code.ACCEPTED)


func own_dart() -> int:
	for id: int in mc.view().ships():
		if mc.view().owner(id) == 0:
			return id
	return 0


func free_match() -> void:
	mc.queue_free()
	mc = null
