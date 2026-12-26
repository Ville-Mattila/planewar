class_name NetSimView extends SimView
## SimView over replicated state (04 s5.6, s3.7): roster, SnapshotDecoder frames sampled at a fractional render tick
## (NetPose; call `sample` before reads, R0 C2-12), the own possessed unit's pilot block, POSSESSED / RELEASED events, the
## team's TEAM_STATE. Ids are EntityIds (roster index = Roster.index_of_slot(slot), generation from ENTITY_META). A field not
## received returns the SimView default with `field_unknown` (NetUnknown, 04 s3.7). Constants mirror EntityStore / Spatial / SimView.

const K_STRUCTURE: int = 0                  ## EntityStore.K_* (def_kind)
const K_SHIP: int = 1
const K_GROUND: int = 2
const K_WRECK: int = 3
const F_ALIVE: int = 1                      ## EntityStore.F_* (flags)
const F_DOCKED: int = 2
const F_POSSESSABLE: int = 8
const F_TETHERED: int = 128                 ## NET-63: derived from the TETHERED pairs (NetTow), never from bit 6 of a ship
const MASK_PROJECTILE: int = 16             ## Spatial.MASK_PROJECTILE (ids_near masks are 1 << kind)
const BOOST_MASK: int = 3                   ## PilotBlock.boost_state bits 0-1 = SimView.boost_state
const SERVICE_DOCKED: int = 1               ## SimView.service_state DOCKED
const BYTE_MAX: float = 255.0               ## u8 fractions (hp, flip_cooldown01, service_progress)
const FUEL_DS: float = 0.1                  ## pilot block fuel unit (04 s3.3)
const NONE: int = 255
const TEAMS: int = 8
const SHOT_STRIDE: int = 5                  ## read_shots info row: shooter roster index, seed, spawn tick, team, projectile def
const SHOT_TEAM: int = 3; const SHOT_PROJECTILE: int = 4

var team_id: int = 0                        ## the client's team (WELCOME)
var slot_id: int = -1                       ## the client's player slot (WELCOME)
var possessed_index: int = -1               ## roster index of the own possessed unit (POSSESSED event), -1 none
var render_tick: float = 0.0
var stale: bool = false                     ## render_tick is more than 3 ticks past the newest snapshot: frozen
var team_wire: TeamStateWire = TeamStateWire.new()
var pose: NetPose
var tow: NetTow                             ## NET-63: wreck <-> towing ship pairs from TETHERED / UNTETHERED
var detail: TeamDetailState               ## TEAM_DETAIL rows and DOCKED pairs (NET-39)
var players: NetPlayers = NetPlayers.new()
var shots: NetShots = NetShots.new()      ## PROJECTILE_BATCH shots (NET-67): no EntityId, never in projectiles_near
var roster: Roster
var decoder: SnapshotDecoder
var defs: NetDefs = NetDefs.new()
var terrain: Terrain = null
var _possessor: PackedByteArray = PackedByteArray()
var _possessor_gen: PackedInt32Array = PackedInt32Array()
var _def_reads: NetDefReads = NetDefReads.new()
var _lists: NetLiveLists = NetLiveLists.new()
var _team_view: TeamStateView = TeamStateView.new()
var _team_other: TeamStateView = TeamStateView.new()
var _player_views: Array[PlayerStateView] = []
var _team_in: TeamStateWire = TeamStateWire.new()
var _status_in: PackedInt32Array = PackedInt32Array()


func _init(roster_ref: Roster, decoder_ref: SnapshotDecoder) -> void:
	roster = roster_ref
	decoder = decoder_ref
	pose = NetPose.new(decoder.store, roster)
	pose.decoder = decoder
	tow = NetTow.new(roster_ref)
	detail = TeamDetailState.new(roster_ref)
	for _s: int in NetPlayers.SLOTS:
		_player_views.append(PlayerStateView.new())
	var _a: int = _possessor.resize(Roster.CAPACITY)
	_possessor.fill(NONE)
	var _b: int = _possessor_gen.resize(Roster.CAPACITY)


## Defs (gravity and barrel tables, radii, hp) and the map's terrain; the decoder's gravity, dt and barrel table follow.
func bind(net_defs: NetDefs, map_terrain: Terrain) -> void:
	defs = net_defs
	terrain = map_terrain
	decoder.gravity = defs.gravity
	decoder.dt = 1.0 / float(defs.tick_hz)
	decoder.gravity_def = defs.gravity_def
	decoder.barrel_def = defs.held_def
	pose.gravity = defs.gravity
	pose.dt = decoder.dt
	pose.gravity_def = defs.gravity_def


## A new connection (NET-20): the replicated state is forgotten; defs, terrain and field capacities stay.
func reset_state() -> void:
	_possessor.fill(NONE)
	possessed_index = -1
	team_wire = TeamStateWire.new()
	tow = NetTow.new(roster)
	var capacity: PackedInt32Array = detail.field_capacity
	detail = TeamDetailState.new(roster)
	detail.field_capacity = capacity
	shots = NetShots.new()
	stale = false


## Picks the frames for `render_tick` (04 s5.6): interpolation, dead reckoning <= 3 ticks, then frozen + stale.
func sample(at_render_tick: float) -> void:
	render_tick = at_render_tick
	tow.apply(at_render_tick)
	pose.sample(at_render_tick)
	stale = pose.stale
	shots.step(self)


func read_shots(out_pos: PackedVector3Array, out_vel: PackedVector3Array, out_info: PackedInt32Array) -> int: return shots.read(self, out_pos, out_vel, out_info)
func read_bursts(out_pos: PackedVector3Array) -> int: return shots.read_bursts(out_pos)


## TETHERED (`tethered`, wreck index, ship index) / UNTETHERED, WRECK_SALVAGED or a wreck's DEATH (not tethered) stamped
## `at_tick` (the EVENTS packet tick); applied by `sample` once the render tick reaches it (NetTow). NET-63.
func on_tow(wreck_index: int, ship_index: int, tethered: bool, at_tick: int) -> void:
	tow.queue(wreck_index, ship_index, tethered, at_tick)


## ROSTER_REMOVE of roster index `index` (ClientSession): its tow and dock pairs end (NetTow.on_remove).
func on_roster_remove(index: int) -> void:
	tow.on_remove(index)
	detail.on_remove(index)


## TEAM_STATE, TEAM_DETAIL or PLAYER_STATUS (received at `at_tick`); false when malformed (nothing changes).
func on_team_message(b: PackedByteArray, at_tick: int) -> bool:
	if b[0] == Protocol.TEAM_DETAIL:
		return detail.receive(b)
	if b[0] == Protocol.PLAYER_STATUS:
		if not PlayerStatusCodec.decode(b, _status_in):
			return false
		players.on_status(_status_in[0], _status_in[1], at_tick, _status_in[3])
		return true
	if not TeamStateCodec.decode(b, _team_in):
		return false
	set_team_state(_team_in)
	return true


## POSSESSED (player) / RELEASED (player NONE) for roster index `index`; the own slot's possession follows.
func set_possessor(index: int, player: int) -> void:
	if index < 0 or index >= Roster.CAPACITY:
		return
	_possessor[index] = player & 0xFF
	_possessor_gen[index] = roster.generation_of(index)
	players.set_possessed(index, player if player != NONE else -1)
	if player != NONE and player == slot_id:
		possessed_index = index
	elif possessed_index == index:
		possessed_index = -1


func set_team_state(w: TeamStateWire) -> void:
	if w.tick >= team_wire.tick:
		team_wire.copy_from(w)


## TEAM_STATE.flags (TeamStateView bits 1, 2, 4 CORE_SHIELD_UP, 8) of the own team; 0 otherwise / before the first.
func team_flags(t: int) -> int: return team_wire.flags if t == team_id and team_wire.tick > 0 else 0


## The 04 s3.7 `unknown` bit (R0 B.23 A-117): a carried accessor of `id` is not received, or `id` is not live.
func unknown(id: int) -> bool:
	var i: int = index_of(id)
	return i < 0 or NetUnknown.any_carried(self, i)


## True when accessor `accessor` of `id` is not received (it returns the SimView default); true for a dead id.
func field_unknown(id: int, accessor: StringName) -> bool:
	var i: int = index_of(id)
	return i < 0 or NetUnknown.field(self, i, accessor)


## Roster index of a live replicated unit / structure / wreck EntityId, else -1 (projectiles: entry_of).
func index_of(id: int) -> int:
	if id <= 0 or EntityId.is_projectile(id):
		return -1
	var i: int = EntityId.slot(id)
	if i >= Roster.ENTITY_SLOTS or not roster.has(i) or roster.generation_of(i) != EntityId.gen(id) or not pose.present(i):
		return -1
	return i


## Roster index of any live replicated EntityId incl. projectile entities (A-112), else -1: alive / pos / vel / basis / def_id /
## owner / team / radius / def_kind / read_poses / cell and proximity lists; others answer the default.
func entry_of(id: int) -> int:
	if id <= 0 or not EntityId.is_projectile(id):
		return index_of(id)
	var i: int = Roster.index_of_slot(EntityId.slot(id))
	if i < 0 or not roster.has(i) or roster.generation_of(i) != EntityId.gen(id) or not pose.present(i):
		return -1
	return i


## True when roster index `i` has an entry and a replicated state (the live set every list accessor walks).
func live(i: int) -> bool: return roster.has(i) and pose.present(i)


## EntityId of roster index `i`.
func id_at(i: int) -> int:
	return EntityId.make(Roster.slot_of_index(i), roster.generation_of(i))


## The own possessed unit's roster index while a pilot block has arrived, else -1.
func own_index() -> int: return _own()


func _own() -> int:
	return possessed_index if possessed_index >= 0 and decoder.pilot_tick > 0 else -1


func flags_byte(i: int) -> int:
	var f: BaselineFrame = pose.frame()
	return f.flags[i] if f != null else 0


func alive(id: int) -> bool:
	return entry_of(id) >= 0


func pos(id: int) -> Vector3:
	var i: int = entry_of(id)
	return pose.pos_of(i) if i >= 0 else Vector3.ZERO


func vel(id: int) -> Vector3:
	var i: int = entry_of(id)
	return pose.vel_of(i) if i >= 0 else Vector3.ZERO


func basis(id: int) -> Basis:
	var i: int = entry_of(id)
	if i < 0 or not pose.has_ori(i):
		return Basis.IDENTITY
	var q: Vector4 = pose.rot_of(i)
	return Basis(Quaternion(q.x, q.y, q.z, q.w))


func def_id(id: int) -> int:
	var i: int = entry_of(id)
	return roster.def_of(i) if i >= 0 else -1


func owner(id: int) -> int:
	var i: int = entry_of(id)
	return _u8(roster.owner_of(i)) if i >= 0 else -1


func team(id: int) -> int:
	var i: int = entry_of(id)
	return _u8(roster.team_of(i)) if i >= 0 else -1


func hp01(id: int) -> float: return NetDefReads.hp01(self, id)

func fuel01(id: int) -> float: return NetOwnReads.fuel01(self, id)

func ammo(id: int) -> int: return NetOwnReads.ammo(self, id)

func bombs(id: int) -> int: return NetOwnReads.bombs(self, id)

func rockets(id: int) -> int: return NetOwnReads.rockets(self, id)

func control_state(id: int) -> int:
	var i: int = index_of(id)
	return Codec.flags_control(flags_byte(i)) if i >= 0 else 0


func possessor(id: int) -> int:
	var i: int = index_of(id)
	if i < 0 or _possessor_gen[i] != roster.generation_of(i):
		return -1
	return _u8(_possessor[i])


func ai_tag(id: int) -> int:
	var i: int = index_of(id)
	var f: BaselineFrame = pose.frame()
	return f.ai[i] if i >= 0 and f != null and roster.team_of(i) == team_id else 0


func flags(id: int) -> int: return NetDefReads.flags(self, id)


## A wreck's towing ship (R0 B.34 A-165), else the pad <-> docked ship pair (R0 B.23 A-116); 0 otherwise.
func link(id: int) -> int: return NetTeamReads.link(self, id)


func radius(id: int) -> float:
	var i: int = entry_of(id)
	if i < 0 or not defs.valid(roster.def_of(i)):
		return 0.0
	return defs.radius[roster.def_of(i)]            # a split wreck: the hull's def radius, field_unknown (R0 B.22 A-114)


func def_kind(id: int) -> int:
	var i: int = entry_of(id)
	return defs.kind_of(roster.def_of(i), i) if i >= 0 else -1


func boost_state(id: int) -> int: return NetOwnReads.boost_state(self, id)

func boost_cooldown01(id: int) -> float: return NetOwnReads.boost_cooldown01(self, id)

func flip_cooldown01(id: int) -> float: return NetOwnReads.flip_cooldown01(self, id)

func dock_state(id: int) -> int: return NetOwnReads.dock_state(self, id)

func service_progress(id: int) -> Vector3: return NetOwnReads.service_progress(self, id)

func service_state(id: int) -> int:
	var i: int = index_of(id)
	return SERVICE_DOCKED if i >= 0 and (flags_byte(i) & Codec.FLAG_DOCKED) != 0 else 0


func barrel_elevation(id: int) -> float: return _def_reads.barrel_elevation(self, id)

func shield01(id: int) -> float: return _def_reads.shield01(self, id)

func wreck_ore(id: int) -> float: return NetDefReads.wreck_ore(self, id)

func incoming_rockets(id: int) -> int: return NetOwnReads.incoming_rockets(self, id)

func tick() -> int: return maxi(floori(render_tick), 0)

func match_clock_s() -> float: return maxf(render_tick, 0.0) / float(defs.tick_hz)

func terrain_height(dir: Vector3) -> float: return terrain.height_at(dir) if terrain != null else 0.0

func ships() -> PackedInt32Array:
	_lists.refresh(self)
	return NetLiveLists.ids(self, _lists.ships)

func structures() -> PackedInt32Array:
	_lists.refresh(self)
	return NetLiveLists.ids(self, _lists.structures)

func wrecks() -> PackedInt32Array:
	_lists.refresh(self)
	return NetLiveLists.ids(self, _lists.wrecks)

func visible_ids(t: int) -> PackedInt32Array: return NetRosterQueries.visible_ids(self, t)

func visible_to(t: int, id: int) -> bool:
	var i: int = index_of(id)
	return i >= 0 and t >= 0 and t < TEAMS and (t == team_id or team_id == Protocol.SLOT_SPECTATOR or roster.team_of(i) == t)


func visible_enemy_ships(t: int, out: PackedInt32Array) -> int: return NetRosterQueries.enemy_ships(self, t, out)

func ids_in_cell(cell: int) -> PackedInt32Array: return NetRosterQueries.in_cell(self, cell)

func ids_near(p: Vector3, r: float, mask: int) -> PackedInt32Array: return NetRosterQueries.near(self, p, r, mask)


## Replicated projectile entities within `r` whose team bit is in `team_mask` (A-112; client-spawned slugs have no id).
func projectiles_near(p: Vector3, r: float, team_mask: int) -> PackedInt32Array: return NetRosterQueries.projectiles_near(self, p, r, team_mask)

func nearest_friendly_pad(id: int) -> int:
	var i: int = index_of(id)
	return NetRosterQueries.nearest_pad(self, i) if i >= 0 else 0


func tech_available(t: int, d: int) -> bool:
	return NetRosterQueries.tech_available(self, t, d)


func order_head(id: int) -> OrderSpec: return NetTeamReads.order_head(self, id)
func pending_order(id: int) -> OrderSpec: return NetTeamReads.pending_order(self, id)
func order_issuer(id: int) -> int: return NetTeamReads.order_issuer(self, id)
func pad_occupant(pad: int) -> int: return NetTeamReads.pad_occupant(self, pad)
func pad_queue(pad: int) -> PackedInt32Array: return NetTeamReads.pad_queue(self, pad)
func production_queue(factory: int) -> PackedInt32Array: return NetTeamReads.production_queue(self, factory)
func production_progress01(factory: int) -> float: return NetTeamReads.production_progress01(self, factory)
func auto_replenish_target(player: int, d: int) -> int: return NetTeamReads.auto_replenish_target(self, player, d)
func supply01(id: int) -> float: return NetTeamReads.supply01(self, id)
func field_remaining(node: int) -> int: return NetTeamReads.field_remaining(self, node)
func player_score(slot: int) -> Vector2i: return NetTeamReads.player_score(self, slot)

func team_state(t: int) -> TeamStateView:
	if t < 0 or t >= TEAMS:
		return null
	return NetTeamReads.team_state(self, t, _team_view if t == team_id else _team_other)

func player_state(slot: int) -> PlayerStateView:
	if slot < 0 or slot >= NetPlayers.SLOTS:
		return null
	return NetTeamReads.player_state(self, slot, _player_views[slot])


## TEAM_STATE and TEAM_DETAIL reads delegate to NetOwnReads / NetTeamReads (own team only; other teams ZERO / unknown).
func stockpile(t: int) -> Vector3: return NetOwnReads.stockpile(self, t)

func stockpile_cap(t: int) -> Vector2i: return NetOwnReads.stockpile_cap(self, t)

func power_balance(t: int) -> Vector2: return NetOwnReads.power_balance(self, t)

func unit_count(player: int) -> int: return NetOwnReads.unit_count(self, player)


## True when a TEAM_STATE for team `t` (the own team) has arrived.
func team_flags_known(t: int) -> bool: return t == team_id and team_wire.tick > 0


## R0 B.11 A-56 over the sampled mirror (projectiles A-112): NetRosterQueries.read_poses, the EntityViewPool.sync hot path.
func read_poses(ids: PackedInt32Array, out_pos: PackedVector3Array, out_rot: PackedVector4Array) -> int: return NetRosterQueries.read_poses(self, ids, out_pos, out_rot)

static func _u8(v: int) -> int:
	return -1 if v == NONE else v
