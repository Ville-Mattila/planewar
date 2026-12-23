class_name NetViewRig extends RefCounted
## Test helper (NET-17): a minimal in-process server for ClientSession over LocalTransport. It plays the
## ServerSession role NET-15 will own: HELLO -> WELCOME, LOADED -> ENTITY_META + the first FULL SNAPSHOT; then per
## `send_tick` it fills a SnapshotFrame from the SimWorld's LocalSimView and its ProjectileStore (the NET-15 adapter,
## test-side; projectile entities of the four replicated kinds, R0 B.22 A-112),
## runs prepare_tick once, and sends each client ENTITY_META for new entries, POSSESSED events, TEAM_STATE (own team)
## and its SNAPSHOT (every visible entity in tier A, against the client's acked baseline, pilot block for the
## client's possessed unit). `snap_world` moves every live entity onto the wire lattice (Codec round trip) so a
## decoded value can be compared exactly with the store (TEST-02 factory).

var world: SimWorld
var content: ContentSet
var local: SimView
var clock: LocalClock = LocalClock.new()
var server: LocalTransport
var codec: SnapshotCodec
var roster: Roster = Roster.new()
var defs: NetDefs                           ## the barrel tables (NET-61): SnapshotFrame.set_barrel for ground units
var frame: SnapshotFrame = SnapshotFrame.new()
var sessions: Array[ClientSession] = []
var conns: PackedInt32Array = PackedInt32Array()
var slots: PackedInt32Array = PackedInt32Array()
var teams: PackedInt32Array = PackedInt32Array()
var loaded: PackedByteArray = PackedByteArray()
var stores: Array[BaselineStore] = []
var known: Array[PackedByteArray] = []      ## per client: roster indices whose ENTITY_META was sent
var router: EventRouter = EventRouter.new() ## NET-63: `send_events` routes SimWorld events through the real router
var auds: Array[EventAudience] = []         ## per client (roster scope against the server roster)
var bytes_snapshot: PackedInt64Array = PackedInt64Array()
var senders: Array[TeamDetailSender] = []   ## per client: the NET-39 TEAM_DETAIL change tracker
var tick: int = 0
var snapshot_ticks: int = 0


func _init(w: SimWorld, c: ContentSet, model: FaultModel = null) -> void:
	world = w
	content = c
	local = w.view()
	server = LocalTransport.new_server(clock)
	if model != null:
		server.set_fault_model(model)
	codec = SnapshotCodec.new(c.rules.gravity, c.rules.tick_hz)
	defs = NetDefs.new(c)
	var _r: int = server.packet.connect(_on_server_packet)
	tick = w.tick()


func add_client(slot: int, team_id: int) -> ClientSession:
	var ep: LocalTransport = server.connect_client()
	var cs: ClientSession = ClientSession.new(ep, slot)
	cs.configure(content, world.terrain())
	var hash: PackedByteArray = PackedByteArray()
	var _r: int = hash.resize(Protocol.HASH_BYTES)
	var _ok: bool = cs.hello(hash, PackedByteArray([1, 2, 3]), Protocol.Platform.LINUX, Protocol.WireInputClass.POINTER, Protocol.Role.PLAYER)
	sessions.append(cs)
	var _a: bool = conns.push_back(ep.server_conn_of())
	var _b: bool = slots.push_back(slot)
	var _c: bool = teams.push_back(team_id)
	var _d: bool = loaded.push_back(0)
	stores.append(BaselineStore.new(team_id))
	senders.append(TeamDetailSender.new(defs))
	var aud: EventAudience = EventAudience.new(roster)
	aud.team = team_id
	aud.player = slot
	auds.append(aud)
	var k: PackedByteArray = PackedByteArray()
	var _e: int = k.resize(Roster.CAPACITY)
	known.append(k)
	var _f: bool = bytes_snapshot.push_back(0)
	return cs


## Advance the shared clock one tick and poll server + clients (ClientSession.tick).
func pump(n: int = 1) -> void:
	for _i: int in n:
		clock.advance_tick()
		server.poll()
		for cs: ClientSession in sessions:
			cs.tick()
			if cs.state == ClientSession.State.LOADING:
				var mh: PackedByteArray = PackedByteArray()
				var _r: int = mh.resize(Protocol.HASH_BYTES)
				cs.mark_loaded(mh)


## One server tick at `tick` (the caller steps or edits the world first): snapshot, meta, events, team state.
func send_tick(at_tick: int) -> void:
	tick = at_tick
	fill_frame()
	codec.prepare_tick(frame)
	for k: int in sessions.size():
		if loaded[k] != 0:
			_send_client(k)


## Routes `events` (a drain of the world, sim order) to every loaded client as reliable EVENTS packets stamped `tick`
## (call after `send_tick`, so ENTITY_META of the tick's new entities is already on the wire). NET-63.
func send_events(events: Array[SimEvent]) -> void:
	for k: int in sessions.size():
		if loaded[k] == 0:
			continue
		var one: Array[EventAudience] = [auds[k]]
		router.route(tick, events, one)
		for p: PackedByteArray in auds[k].outbox:
			server.send(conns[k], Protocol.CH_EVENTS, p, true)
		auds[k].clear_out()


## Sends client k a ROSTER_REMOVE (`reason` = Protocol.RosterRemoveReason) for roster `index` and forgets that it knew it, so the
## next `send_tick` that still shows the entity sends its ENTITY_META again (a same-generation re-entry). NET-63.
func send_remove(k: int, index: int, reason: int = Protocol.RosterRemoveReason.OUT_OF_VISION) -> void:
	var out: Array[PackedByteArray] = []
	var _n: int = RosterCodec.encode_remove(PackedInt32Array([index]), PackedInt32Array([reason]), out)
	for p: PackedByteArray in out:
		server.send(conns[k], Protocol.CH_EVENTS, p, true)
	known[k][index] = 0


func _send_client(k: int) -> void:
	var t: int = teams[k]
	var vis: PackedInt32Array = codec.team_visible(t)          # V incl. projectiles via shooter / target (A-112)
	var fresh: PackedInt32Array = PackedInt32Array()
	for s: int in vis:
		if known[k][s] == 0:
			known[k][s] = 1
			var _b: bool = fresh.push_back(s)
	if not fresh.is_empty():
		var metas: Array[PackedByteArray] = []
		var _m: int = RosterCodec.encode_meta(roster, fresh, metas)
		for m: PackedByteArray in metas:
			server.send(conns[k], Protocol.CH_EVENTS, m, true)
		_send_possessed(k, fresh)
	if tick % 15 == 0 or not fresh.is_empty():
		server.send(conns[k], Protocol.CH_SNAPSHOT, team_state_bytes(t), false)
		send_team_detail(k)
	var out: Array[PackedByteArray] = []
	var _n: int = codec.encode(stores[k], tick, vis, PackedInt32Array(), PackedInt32Array(), pilot_for(slots[k]), out)
	for p: PackedByteArray in out:
		bytes_snapshot[k] += p.size()
		server.send(conns[k], Protocol.CH_SNAPSHOT, p, false)
	snapshot_ticks += 1


## TEAM_DETAIL (FULL first) of client k's team: the rows that changed, on the reliable channel.
func send_team_detail(k: int) -> void:
	for m: PackedByteArray in senders[k].build(local, teams[k], tick, match_slots()):
		server.send(conns[k], Protocol.CH_EVENTS, m, true)


## Every player slot of the match (the world's players plus the joined sessions).
func match_slots() -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for s: int in 8:
		var ps: PlayerStateView = local.player_state(s)
		if ps.kind != PlayerStateView.new().kind or slots.has(s):
			var _a: bool = out.push_back(s)
	return out


func _send_possessed(k: int, fresh: PackedInt32Array) -> void:
	var buf: PackedByteArray = PackedByteArray()
	var _r: int = buf.resize(1200)
	var at: int = EventCodec.write_header(buf, tick)
	var n: int = 0
	for s: int in fresh:
		var id: int = EntityId.make(Roster.slot_of_index(s), roster.generation_of(s))
		if local.possessor(id) >= 0:
			at = EventCodec.write_event(buf, at, Protocol.EventKind.POSSESSED, PackedInt32Array([s, local.possessor(id)]), 0)
			n += 1
	if n > 0:
		buf[5] = n
		server.send(conns[k], Protocol.CH_EVENTS, buf.slice(0, at), true)


## Every live store entity (ground units from the store: SimView lists none; NET-61) and every live projectile of a
## replicated kind into `frame`, roster kept in step; a ground unit's barrel byte through NetDefs.barrel_byte.
func fill_frame() -> void:
	var ids: PackedInt32Array = PackedInt32Array()
	for list: PackedInt32Array in [local.structures(), local.ships(), local.wrecks()]:
		ids.append_array(list)
	var st: EntityStore = world.store()
	for s: int in st.ground:
		var _g: bool = ids.push_back(st.id_of(s))
	var ps: ProjectileStore = world.projectiles()
	var proj: PackedInt32Array = PackedInt32Array()
	for i: int in ps.live:
		if SnapshotFrame.replicated_kind(ps.kind[i]):
			var _p: bool = proj.push_back(i)
	frame.resize(ids.size() + proj.size())
	frame.tick = tick
	for r: int in ids.size():
		var id: int = ids[r]
		var s: int = EntityId.slot(id)
		if not roster.has(s) or roster.generation_of(s) != EntityId.gen(id):
			var _a: bool = roster.add(s, EntityId.gen(id), local.def_id(id), local.owner(id) & 0xFF, local.team(id) & 0xFF)
		var bits: int = Codec.FLAG_DOCKED if (local.flags(id) & EntityStore.F_DOCKED) != 0 else 0
		bits |= ClassFlags.bit(defs, local.def_id(id), s, local.cargo(id), local.flags(id), local.shield01(id) > 0.0)   # bit 6 per def class (NET-63, NET-66)
		var vis: int = 0
		for t: int in 8:
			vis |= (1 << t) if local.visible_to(t, id) else 0
		frame.set_entity(r, s, local.pos(id), local.vel(id), local.basis(id).get_rotation_quaternion(), local.hp01(id),
				Codec.make_flags(local.control_state(id), bits), local.team(id) & 0xFF, local.ai_tag(id), false, vis)
		frame.gen[r] = EntityId.gen(id)
		var d: int = local.def_id(id)
		frame.set_barrel(r, defs.barrel_byte(d, local.shield01(id) if defs.dome[d] != 0 else local.barrel_elevation(id)))
	for k: int in proj.size():
		_fill_projectile(ps, proj[k], ids.size() + k)


func _fill_projectile(ps: ProjectileStore, i: int, r: int) -> void:
	var id: int = ps.id_of(i)
	var s: int = EntityId.slot(id)
	var idx: int = Roster.index_of_slot(s)
	var def: int = DefRanges.PROJECTILE_BASE + ps.projectile_def[i]
	if not roster.has(idx) or roster.generation_of(idx) != EntityId.gen(id):
		var _a: bool = roster.add(idx, EntityId.gen(id), def, ps.owner[i], ps.team[i])
	frame.set_projectile(r, s, ps.kind[i], ps.pos[i], ps.vel[i], ps.team[i], content.projectiles[ps.projectile_def[i]].gravity,
			ps.shooter[i], ps.target[i], EntityId.gen(id))


## The pilot block of player `slot`'s possessed unit, or null.
func pilot_for(slot: int) -> PilotBlock:
	for id: int in local.ships():
		if local.possessor(id) == slot:
			var p: PilotBlock = PilotBlock.new()
			var sd: ShipDef = content.ships[local.def_id(id) - DefRanges.SHIP_BASE]
			p.fuel_ds = roundi(local.fuel01(id) * sd.fuel_s * 10.0)
			p.ammo = local.ammo(id)
			p.bombs = local.bombs(id)
			p.rockets = local.rockets(id)
			p.hull = roundi(local.hp01(id) * float(sd.hp))
			p.incoming_rockets = local.incoming_rockets(id)
			p.boost_state = PilotBlock.boost_byte(local.boost_state(id), local.boost_cooldown01(id))
			p.flip_cooldown = roundi(local.flip_cooldown01(id) * 255.0)
			p.dock_state = local.dock_state(id)
			p.towing = (local.flags(id) & NetSimView.F_TETHERED) != 0
			return p
	return null


func team_state_bytes(t: int) -> PackedByteArray:
	var ts: TeamStateView = local.team_state(t)
	var w: TeamStateWire = TeamStateWire.new()
	w.tick = maxi(tick, 1)
	w.ore = ts.ore
	w.ice = ts.ice
	w.ore_cap = ts.ore_cap
	w.ice_cap = ts.ice_cap
	w.power_supply = roundi(ts.power_supply)
	w.power_demand = roundi(ts.power_demand)
	w.unit_cap = ts.unit_cap
	w.structure_cap = ts.structure_cap
	w.flags = ts.flags & TeamStateCodec.FLAGS_MASK
	for m: int in ts.members:
		var ps: PlayerStateView = local.player_state(m)
		w.add_member(m, ps.unit_count, ps.structure_count)
	return TeamStateCodec.encode(w)


## Moves every live store entity onto the wire lattice: pos = dequantize(quantize(pos)) and the orientation round trip
## repeated to a fixed point (smallest-three re-rounding near a largest-component tie moves once more), vel through the
## decoder's own conversion (NetPose), so the decoded value equals the store exactly. Returns false (and the factory's
## contract then fails loudly) when some entity did not reach a fixed point in SNAP_ROUNDS round trips.
const SNAP_ROUNDS: int = 8


## The wire-lattice point for `p`: the quantise / dequantise round trip to a fixed point, kept in p's GRID_HASH cell
## (Spatial's) by a one-level nudge when the round trip crosses a cell edge (the TEST-02 scene sits entities on z = 0,
## a GRID_HASH edge; ids_in_cell compares cells, NET-58), so snapping never changes which hash cell holds an entity.
static func lattice(p: Vector3) -> int:
	var pq: int = _fixed(Codec.quantize_pos(p))
	var want: int = Sphere.cell_of(p, Sphere.GRID_HASH)
	if Sphere.cell_of(Codec.dequantize_pos(pq), Sphere.GRID_HASH) == want:
		return pq
	var lv: Vector3i = Vector3i((pq >> 16) & 0xFFFF, (pq >> 32) & 0xFFFF, (pq >> 48) & 0xFFFF)
	var best: int = pq
	var best_d: float = INF
	for k: int in 125:                                   # +-2 levels per axis, each taken to its fixed point
		var d: Vector3i = Vector3i(k % 5 - 2, MathX.floori_div(k, 5) % 5 - 2, MathX.floori_div(k, 25) - 2)
		var q2: int = _fixed(Codec.pack_pos(pq & 0xFFFF, lv.x + d.x, lv.y + d.y, lv.z + d.z))
		var p2: Vector3 = Codec.dequantize_pos(q2)
		if Sphere.cell_of(p2, Sphere.GRID_HASH) == want and p2.distance_to(p) < best_d:
			best = q2
			best_d = p2.distance_to(p)
	return best


static func _fixed(q: int) -> int:
	var pq: int = q
	for _k: int in SNAP_ROUNDS:
		var again: int = Codec.quantize_pos(Codec.dequantize_pos(pq))
		if again == pq:
			break
		pq = again
	return pq


func snap_world() -> bool:
	var st: EntityStore = world.store()
	var ok: bool = true
	for list: PackedInt32Array in [st.structures, st.ships, st.ground, st.wrecks]:
		for s: int in list:
			ok = _snap(st, s) and ok
	var ps: ProjectileStore = world.projectiles()
	for i: int in ps.live:
		var pv: PackedVector3Array = _snap_pv(ps.pos[i], ps.vel[i])
		ps.pos[i] = pv[0]
		ps.vel[i] = pv[1]
		ok = Codec.quantize_pos(pv[0]) == Codec.quantize_pos(Codec.dequantize_pos(Codec.quantize_pos(pv[0]))) and ok
	world.spatial.rebuild()                    # the local view's hash follows the snapped positions
	return ok


## [pos, vel] moved onto the wire lattice (`lattice`, vel through NetPose's conversion).
func _snap_pv(p0: Vector3, v0: Vector3) -> PackedVector3Array:
	var pq: int = lattice(p0)
	var cell: int = Codec.pos_cell(pq)
	return PackedVector3Array([Codec.dequantize_pos(pq), NetPose.fine_to_world(DeadReckon.fine_from_bits(Codec.quantize_vel(v0, cell)), cell)])


func _snap(st: EntityStore, s: int) -> bool:
	var pq: int = lattice(st.pos[s])
	st.pos[s] = Codec.dequantize_pos(pq)
	var cell: int = Codec.pos_cell(pq)
	st.vel[s] = NetPose.fine_to_world(DeadReckon.fine_from_bits(Codec.quantize_vel(st.vel[s], cell)), cell)
	var f: Vector3 = st.fwd[s]
	var u: Vector3 = st.up[s]
	var bits: int = Codec.quantize_quat(Basis(f.cross(u), u, -f).get_rotation_quaternion())
	var q: Quaternion = Quaternion.IDENTITY
	var j: int = 0
	while j < SNAP_ROUNDS:
		q = NetPose.canonical(Codec.dequantize_quat(bits))
		var again_q: int = Codec.quantize_quat(Basis(q).get_rotation_quaternion())
		j += 1
		if again_q == bits:
			break
		bits = again_q
	var b: Basis = Basis(q)
	st.fwd[s] = -b.z
	st.up[s] = b.y
	var nf: Vector3 = st.fwd[s]
	var nu: Vector3 = st.up[s]
	return Codec.quantize_pos(st.pos[s]) == pq and Codec.quantize_quat(Basis(nf.cross(nu), nu, -nf).get_rotation_quaternion()) == bits


func _on_server_packet(conn: int, channel: int, bytes: PackedByteArray) -> void:
	var k: int = conns.find(conn)
	if k < 0 or bytes.is_empty():
		return
	if bytes[0] == Protocol.HELLO and channel == Protocol.CH_CONTROL:
		server.send(conn, Protocol.CH_CONTROL, welcome_bytes(k), true)
	elif bytes[0] == Protocol.LOADED:
		loaded[k] = 1
	elif bytes[0] == Protocol.SNAPSHOT_ACK and bytes.size() == SessionCodec.ACK_BYTES:
		stores[k].ack(bytes.decode_u32(1))
	elif bytes[0] == Protocol.PING and bytes.size() == SessionCodec.PING_BYTES:
		server.send(conn, Protocol.CH_INPUT, SessionCodec.encode_pong(bytes.decode_u32(1), tick, int(clock.now_ms())), false)


func welcome_bytes(k: int) -> PackedByteArray:
	var w: WelcomeInfo = WelcomeInfo.new()
	w.conn_id = conns[k]
	w.slot = slots[k]
	w.team = teams[k]
	w.session_id = 1000 + k
	var _r: int = w.secret.resize(Protocol.SECRET_BYTES)
	w.tick = tick
	w.server_ms = int(clock.now_ms())
	w.map_id = "tiny_test"
	var _h: int = w.map_hash.resize(Protocol.HASH_BYTES)
	for i: int in sessions.size():
		w.add_player(slots[i], teams[i], Protocol.PlayerKind.HUMAN, Protocol.DOCTRINE_HIDDEN, 2, "p%d" % slots[i])
	for s: int in match_slots():
		if slots.has(s):
			continue
		var ps: PlayerStateView = local.player_state(s)
		var doctrine: int = defs.doctrine_ids.find(String(ps.doctrine))
		w.add_player(s, ps.team, ps.kind, doctrine if doctrine >= 0 else Protocol.DOCTRINE_HIDDEN, 2, "p%d" % s)
	return SessionCodec.encode_welcome(w)
