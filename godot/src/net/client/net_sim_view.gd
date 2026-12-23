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

var team_id: int = 0                        ## the client's team (WELCOME)
var slot_id: int = -1                       ## the client's player slot (WELCOME)
var possessed_index: int = -1               ## roster index of the own possessed unit (POSSESSED event), -1 none
var render_tick: float = 0.0
var stale: bool = false                     ## render_tick is more than 3 ticks past the newest snapshot: frozen
var team_wire: TeamStateWire = TeamStateWire.new()
var pose: NetPose
var tow: NetTow                             ## NET-63: wreck <-> towing ship pairs from TETHERED / UNTETHERED
var roster: Roster
var decoder: SnapshotDecoder
var defs: NetDefs = NetDefs.new()
var terrain: Terrain = null
var _possessor: PackedByteArray = PackedByteArray()
var _possessor_gen: PackedInt32Array = PackedInt32Array()
var _dome_last: PackedFloat32Array = PackedFloat32Array()   ## per roster index: the last dome charge seen from a held byte (NET-66), -1 none
var _dome_gen: PackedInt32Array = PackedInt32Array()


func _init(roster_ref: Roster, decoder_ref: SnapshotDecoder) -> void:
	roster = roster_ref
	decoder = decoder_ref
	pose = NetPose.new(decoder.store, roster)
	pose.decoder = decoder
	tow = NetTow.new(roster_ref)
	var _a: int = _possessor.resize(Roster.CAPACITY)
	_possessor.fill(NONE)
	var _b: int = _possessor_gen.resize(Roster.CAPACITY)
	var _c: int = _dome_last.resize(Roster.CAPACITY) | _dome_gen.resize(Roster.CAPACITY)
	_dome_last.fill(-1.0)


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


## Picks the frames for `render_tick` (04 s5.6): interpolation, dead reckoning <= 3 ticks, then frozen + stale.
func sample(at_render_tick: float) -> void:
	render_tick = at_render_tick
	tow.apply(at_render_tick)
	pose.sample(at_render_tick)
	stale = pose.stale


## TETHERED (`tethered`, wreck index, ship index) / UNTETHERED, WRECK_SALVAGED or a wreck's DEATH (not tethered) stamped
## `at_tick` (the EVENTS packet tick); applied by `sample` once the render tick reaches it (NetTow). NET-63.
func on_tow(wreck_index: int, ship_index: int, tethered: bool, at_tick: int) -> void:
	tow.queue(wreck_index, ship_index, tethered, at_tick)


## ROSTER_REMOVE of roster index `index` (ClientSession): its tow pair ends, a removed ship's count is voided (NetTow.on_remove).
func on_roster_remove(index: int) -> void:
	tow.on_remove(index)


## POSSESSED (player) / RELEASED (player NONE) for roster index `index`; the own slot's possession follows.
func set_possessor(index: int, player: int) -> void:
	if index < 0 or index >= Roster.CAPACITY:
		return
	_possessor[index] = player & 0xFF
	_possessor_gen[index] = roster.generation_of(index)
	if player != NONE and player == slot_id:
		possessed_index = index
	elif possessed_index == index:
		possessed_index = -1


func set_team_state(w: TeamStateWire) -> void:
	if w.tick >= team_wire.tick:
		team_wire.copy_from(w)


## TEAM_STATE.flags (TeamStateView bits 1, 2, 4 CORE_SHIELD_UP, 8) of the own team; 0 otherwise / before the first.
func team_flags(t: int) -> int:
	return team_wire.flags if t == team_id and team_wire.tick > 0 else 0


## Any SimView field of `id` not received (04 s3.7 / s5.6 bit) or `id` not live; every entity while NetUnknown.NEVER is non-empty.
func unknown(id: int) -> bool:
	var i: int = index_of(id)
	return i < 0 or not NetUnknown.NEVER.is_empty() or NetUnknown.field(self, i, &"basis") or i != _own()


## True when accessor `accessor` of `id` is not received (it returns the SimView default); true for a dead id.
func field_unknown(id: int, accessor: StringName) -> bool:
	var i: int = index_of(id)
	return i < 0 or NetUnknown.field(self, i, accessor)


## Roster index of a live replicated unit / structure / wreck EntityId, else -1 (projectile ids: entry_of).
func index_of(id: int) -> int:
	if id <= 0 or EntityId.is_projectile(id):
		return -1
	var i: int = EntityId.slot(id)
	if i >= Roster.ENTITY_SLOTS or not roster.has(i) or roster.generation_of(i) != EntityId.gen(id) or not pose.present(i):
		return -1
	return i


## Roster index of any live replicated EntityId incl. projectile entities (A-112), else -1: alive / pos / vel / basis / def_id /
## owner / team / radius / def_kind / read_poses / cell and proximity lists; other accessors answer a projectile id's default.
func entry_of(id: int) -> int:
	if id <= 0 or not EntityId.is_projectile(id):
		return index_of(id)
	var i: int = Roster.index_of_slot(EntityId.slot(id))
	if i < 0 or not roster.has(i) or roster.generation_of(i) != EntityId.gen(id) or not pose.present(i):
		return -1
	return i


## True when roster index `i` has an entry and a replicated state (the live set every list accessor walks).
func live(i: int) -> bool:
	return roster.has(i) and pose.present(i)


## EntityId of roster index `i`.
func id_at(i: int) -> int:
	return EntityId.make(Roster.slot_of_index(i), roster.generation_of(i))


## The own possessed unit's roster index while a pilot block has arrived, else -1.
func own_index() -> int:
	return _own()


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


func hp01(id: int) -> float:
	var i: int = index_of(id)
	if i < 0:
		return 0.0
	if i == _own():
		var m: float = defs.hp[roster.def_of(i)] if defs.valid(roster.def_of(i)) else 0.0
		return clampf(float(decoder.pilot.hull) / m, 0.0, 1.0) if m > 0.0 else 0.0
	var f: BaselineFrame = pose.frame()
	return Codec.dequantize_hp(f.hp[i]) if f != null else 0.0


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


func flags(id: int) -> int:
	var i: int = index_of(id)
	if i < 0:
		return 0
	var out: int = F_ALIVE
	if (flags_byte(i) & Codec.FLAG_DOCKED) != 0:
		out |= F_DOCKED
	var d: int = roster.def_of(i)
	if defs.valid(d) and defs.possessable[d] != 0 and defs.kind_of(d, i) != K_WRECK:
		out |= F_POSSESSABLE
	if tow.tethered(i, flags_byte(i)):
		out |= F_TETHERED
	return out


## The towing ship of a wreck from a TETHERED pair (R0 B.34 A-165); 0 for a free wreck, a late joiner's towed wreck (field_unknown)
## and every other entity (the pad end of a ship's link is NET-39's).
func link(id: int) -> int:
	var i: int = index_of(id)
	var s: int = tow.pair_of(i) if i >= 0 else NetTow.NONE
	return id_at(s) if s >= 0 else 0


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


## R0 B.31 A-152 (NET-61): the barrel byte held from tier A (BaselineFrame.barrel); 0.0 + field_unknown at tier B / C or after a
## KEYFRAME, 0.0 known without a barrel. The possessing client shows this replicated value too (no barrel prediction).
func barrel_elevation(id: int) -> float:
	var i: int = index_of(id)
	var f: BaselineFrame = pose.frame()
	var d: int = roster.def_of(i) if i >= 0 else -1
	return defs.barrel_rad(d, f.barrel[i]) if f != null and defs.valid(d) and defs.barrel_def[d] != 0 else 0.0


## NET-66: a dome def's charge / cap (0..1) from its tier-A byte (within 1 / 255 of the sim); 0.0 when flags bit 6 ("shield up",
## ClassFlags) is clear, for a collapsed / removed dome and for any entity without a dome. Bit 6 up with no byte held (tier B / C,
## after a KEYFRAME) reads the last charge this view saw from a byte (or 1.0 when none) with `field_unknown` true (NetUnknown).
func shield01(id: int) -> float:
	var i: int = index_of(id)
	var d: int = roster.def_of(i) if i >= 0 else -1
	if i < 0 or not defs.valid(d) or defs.dome[d] == 0 or (flags_byte(i) & Codec.FLAG_CLASS_BIT) == 0:
		return 0.0
	var f: BaselineFrame = pose.frame()
	if _dome_gen[i] != roster.generation_of(i):
		_dome_gen[i] = roster.generation_of(i)
		_dome_last[i] = -1.0
	if f != null and f.barrel[i] != 0:
		_dome_last[i] = defs.barrel_rad(d, f.barrel[i])
	return _dome_last[i] if _dome_last[i] >= 0.0 else 1.0


## NET-66: the Ore of a live wreck from its hp byte (the sim's wreck hp is the Ore, `hp01` = Ore / the from-def hp, clamped) x the
## from-def hp: within one hp quantum, saturating at the from-def hp; 0.0 for any other entity or a dead id.
func wreck_ore(id: int) -> float:
	var i: int = index_of(id)
	var d: int = roster.def_of(i) if i >= 0 else -1
	return hp01(id) * defs.hp[d] if i >= 0 and defs.valid(d) and defs.kind_of(d, i) == K_WRECK else 0.0


func incoming_rockets(id: int) -> int: return NetOwnReads.incoming_rockets(self, id)

func tick() -> int: return maxi(floori(render_tick), 0)

func match_clock_s() -> float: return maxf(render_tick, 0.0) / float(defs.tick_hz)

func terrain_height(dir: Vector3) -> float: return terrain.height_at(dir) if terrain != null else 0.0

func ships() -> PackedInt32Array: return NetRosterQueries.of_kinds(self, 1 << K_SHIP)

func structures() -> PackedInt32Array: return NetRosterQueries.of_kinds(self, 1 << K_STRUCTURE)

func wrecks() -> PackedInt32Array: return NetRosterQueries.of_kinds(self, 1 << K_WRECK)

func visible_ids(t: int) -> PackedInt32Array: return NetRosterQueries.visible_ids(self, t)

func visible_to(t: int, id: int) -> bool:
	var i: int = index_of(id)
	return i >= 0 and t >= 0 and t < TEAMS and (t == team_id or roster.team_of(i) == t)


func visible_enemy_ships(t: int, out: PackedInt32Array) -> int: return NetRosterQueries.enemy_ships(self, t, out)

func ids_in_cell(cell: int) -> PackedInt32Array: return NetRosterQueries.in_cell(self, cell)

func ids_near(p: Vector3, r: float, mask: int) -> PackedInt32Array:
	return NetRosterQueries.near(self, p, r, mask)


## Replicated projectile entities within `r` whose team bit is in `team_mask` (A-112; client-spawned slugs have no id).
func projectiles_near(p: Vector3, r: float, team_mask: int) -> PackedInt32Array: return NetRosterQueries.projectiles_near(self, p, r, team_mask)

func nearest_friendly_pad(id: int) -> int:
	var i: int = index_of(id)
	return NetRosterQueries.nearest_pad(self, i) if i >= 0 else 0


func tech_available(t: int, d: int) -> bool:
	return NetRosterQueries.tech_available(self, t, d)


## TEAM_STATE reads delegate to NetOwnReads (own team only; other teams ZERO / unknown).
func stockpile(t: int) -> Vector3: return NetOwnReads.stockpile(self, t)

func stockpile_cap(t: int) -> Vector2i: return NetOwnReads.stockpile_cap(self, t)

func power_balance(t: int) -> Vector2: return NetOwnReads.power_balance(self, t)

func unit_count(player: int) -> int: return NetOwnReads.unit_count(self, player)


## True when a TEAM_STATE for team `t` (the own team) has arrived.
func team_flags_known(t: int) -> bool:
	return t == team_id and team_wire.tick > 0


## R0 B.11 A-56 over the sampled mirror (projectiles A-112): NetRosterQueries.read_poses, the EntityViewPool.sync hot path.
func read_poses(ids: PackedInt32Array, out_pos: PackedVector3Array, out_rot: PackedVector4Array) -> int: return NetRosterQueries.read_poses(self, ids, out_pos, out_rot)

static func _u8(v: int) -> int:
	return -1 if v == NONE else v
