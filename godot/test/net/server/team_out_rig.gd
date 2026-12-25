class_name TeamOutRig extends RefCounted
## NET-70 test helper: a ReconnectRig on three teams, far enough apart to be fogged from each other. Team 0 is humans 0
## and 3 and the bot 4, team 1 is human 1, team 2 is human 2; clients are indexed 0..3 by player slot. Each human has
## a Core, a damaged Refinery and a Dart. Records every PLAYER_STATUS and TEAM_DETAIL a client receives.

const HUMANS: int = 4
const SITE_RAD: PackedFloat32Array = [0.0, 1.9, -1.9, 0.06]   ## per human slot: angle on the planet

var run: ReconnectRig
var world: SimWorld
var statuses: Array[Array] = [[], [], [], []]      ## per client: [slot, status, grace_ticks, flags]
var results: Array[Array] = [[], [], [], []]       ## per client: COMMAND_RESULT codes
var detail_rows: PackedInt32Array = [0, 0, 0, 0]   ## per client: TEAM_DETAIL rows of the team sections since `clear`
var _wire: TeamDetailWire = TeamDetailWire.new()
var _steps: int = 0


## `rules` null: WorldTestKit's at 30 Hz. `loaded`: a deserialized world of an earlier rig, served by a new session.
func _init(rules: MatchRules = null, loaded: SimWorld = null) -> void:
	world = loaded if loaded != null else WorldTestKit.world(7, rules)
	if loaded == null:
		_populate()
	run = ReconnectRig.new(world)
	for p: int in HUMANS:
		var cs: ClientSession = run.add_client(p, team_of(p))
		cs.reconnect.connectors[0] = _connect.bind(p)          # a reconnect's table arrives before the next `step`
		_hear(p)
	run.rig.session.add_bot(4, &"easy")


func _populate() -> void:
	world.add_player(2, 2, &"", PlayerTable.KIND_HUMAN)
	world.add_player(3, 0, &"", PlayerTable.KIND_HUMAN)
	world.add_player(4, 0, &"", PlayerTable.KIND_BOT)
	for p: int in HUMANS:
		var team: int = team_of(p)
		var _c: int = WorldTestKit.spawn(world, &"core", p, team, site(p, 0.0, 0.0))
		var r: int = WorldTestKit.spawn(world, &"refinery", p, team, site(p, 0.02, 0.0))
		set_hp(r, 100.0 + 10.0 * p)
		var _d: int = WorldTestKit.spawn(world, &"dart", p, team, site(p, 0.01, 80.0), Vector3(0.0, 0.0, 40.0))


static func team_of(slot: int) -> int:
	return 0 if slot == 0 or slot >= 3 else slot


static func site(p: int, along: float, alt: float) -> Vector3:
	var a: float = SITE_RAD[p] + along
	return Vector3(cos(a), sin(a), 0.0) * (Sphere.PLANET_RADIUS + alt)


func set_hp(id: int, hp: float) -> void:
	var r: CommandResult = world.apply_command(CommandPayload.debug_set(0, id, CommandPayload.SET_HP, hp))
	assert(r.code == CommandResult.Code.ACCEPTED)


## The live entity of `def` owned by `owner`, 0 = none.
func find(def: StringName, owner: int) -> int:
	var view: SimView = world.view()
	for id: int in view.structures() + view.ships():
		if view.def_id(id) == WorldTestKit.def_id(def) and view.owner(id) == owner:
			return id
	return 0


## The Core of `p` dies in the next step.
func kill_core(p: int) -> void:
	set_hp(find(&"core", p), 0.0)


func client(k: int) -> ClientSession:
	return run.rig.clients[k]


func peer(slot: int) -> ServerPeer:
	return run.rig.session.peer_of_slot(slot)


func step(n: int = 1) -> void:
	for _i: int in n:
		_steps += 1
		for k: int in HUMANS:
			run.rig.frozen[k] = int(_steps % 7 == 0)   # client jitter: acks in lockstep with the server's 15-tick tier
		run.step()                                     # schedule could miss every C frame for good
		for k: int in HUMANS:
			if run.rig.frozen[k] != 0:
				continue                               # not ticked: its results are still the last tick's
			for r: Vector3i in client(k).command_results:
				results[k].append(r.y)
		run.rig.frozen.fill(0)


func clear() -> void:
	for k: int in HUMANS:
		statuses[k].clear()
		results[k].clear()
		run.clear_log(k)
	detail_rows.fill(0)


## The newest flags client `k` was sent for `slot`, 0 = none sent (so a "told TEAM_OUT" check fails without a message).
func flags_of(k: int, slot: int) -> int:
	var out: int = 0
	for row: PackedInt32Array in statuses[k]:
		if row[0] == slot:
			out = row[3]
	return out


## Whether client `k` holds `id` in its roster.
func holds(k: int, id: int) -> bool:
	var r: Roster = client(k).roster_sync.roster
	return r.has(EntityId.slot(id)) and r.generation_of(EntityId.slot(id)) == EntityId.gen(id)


## Every structure and ship of the sim that client `k` does not show as the sim has it (empty = all decode).
func wrong_records(k: int) -> Array[String]:
	var out: Array[String] = []
	var sim: SimView = world.view()
	var cv: SimView = client(k).view()
	for id: int in sim.structures() + sim.ships():
		if not holds(k, id):
			out.append("absent %d" % id)
			continue
		var moving: bool = sim.vel(id).length() > 1.0
		var tol: float = 150.0 if moving else 1.0      # a tier-C ship is dead-reckoned between 2 Hz records
		if cv.def_id(id) != sim.def_id(id) or cv.team(id) != sim.team(id) or cv.owner(id) != sim.owner(id):
			out.append("identity %d" % id)
		elif cv.pos(id).distance_to(sim.pos(id)) > tol:
			out.append("pos %d off %.1f m" % [id, cv.pos(id).distance_to(sim.pos(id))])
		elif absf(cv.hp01(id) - sim.hp01(id)) > 0.01:
			out.append("hp %d" % id)
	return out


func _connect(k: int) -> Transport:
	var t: Transport = run.connector(k)
	if t != null:
		_hear(k)
	return t


func _hear(k: int) -> void:
	var ep: LocalTransport = run.rig.endpoints[k]
	var _c: int = ep.packet.connect(_on_packet.bind(k))


func _on_packet(_conn: int, _channel: int, b: PackedByteArray, k: int) -> void:
	var out: PackedInt32Array = PackedInt32Array()
	if b[0] == Protocol.PLAYER_STATUS and PlayerStatusCodec.decode(b, out):
		statuses[k].append(out)
	elif b[0] == Protocol.TEAM_DETAIL and TeamDetailCodec.decode(b, _wire):
		for s: int in TeamDetailWire.PLAYERS:
			detail_rows[k] += _wire.count(s)
