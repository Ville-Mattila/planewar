class_name FrameFiller extends RefCounted
## The SimView adapter of 04 s7 step 6 (NET-15): once per tick it copies the authoritative world into a SnapshotFrame
## for SnapshotCodec.prepare_tick and keeps the authoritative Roster (def / owner / team / generation per roster index,
## 04 s3.1) in step. Rows: every live structure, ship, ground unit and wreck (roster index = sim slot), then every live
## projectile of a replicated kind (bomb, rocket, siege shell, canister; roster index 1,536 + slot - 4,096, R0 B.22
## A-112). Per row: set_entity, then set_barrel(i, NetDefs.barrel_byte(def_id, SimView.barrel_elevation(id))) (R0 B.32
## A-156, net/MODULE.md N11) with the NetDefs of the ContentSet the clients load. Flags byte: control state, DOCKED,
## flags bit 6 (ClassFlags, NET-63). visible_mask = Vision's team bits plus the own team. under_fire = a HIT target of
## the tick (C-BLIP state UNDER_FIRE, 04 s3.4). Store arrays are read directly where the view would only forward them;
## hp01 and barrel_elevation go through the world's LocalSimView (hp01 only when the raw hp changed, the rotation only when
## fwd / up changed: per-slot caches). No allocation per entity: the frame, the slot -> row table and the caches are sized
## once; the row count changes only through SnapshotFrame.resize.

## The boost byte's remaining-fraction resolution (bits 2-7, 04 s3.7: 1/63 steps).
const BOOST_STEPS: int = 63
const _HP_NONE: float = -1.0e30             ## _hp_c sentinel: no cached hp01 for the slot

var frame: SnapshotFrame = SnapshotFrame.new()
var roster: Roster = Roster.new()
var defs: NetDefs
var rows_entities: int = 0                  ## rows 0 .. rows_entities - 1 are store entities, the rest projectiles
var _content: ContentSet
var _row_of: PackedInt32Array = PackedInt32Array()   ## entity slot -> row this tick, -1 none
var _proj: PackedInt32Array = PackedInt32Array()     ## scratch: replicated projectile local indices of the tick
## Per entity slot caches (03 s12.2: no per-entity objects): the generation / owner / team the slot was last filled with
## (a change re-adds the roster entry and clears the rest), the fwd / up the cached rotation was built from, the raw hp
## the cached hp01 came from, the own-team visibility bit, and whether the def needs ClassFlags / a barrel byte.
var _gen_c: PackedInt32Array = PackedInt32Array()
var _owner_c: PackedInt32Array = PackedInt32Array()
var _team_c: PackedInt32Array = PackedInt32Array()
var _fwd_c: PackedVector3Array = PackedVector3Array()
var _up_c: PackedVector3Array = PackedVector3Array()
var _rot_c: PackedVector4Array = PackedVector4Array()
var _hp_c: PackedFloat64Array = PackedFloat64Array()
var _hp01_c: PackedFloat32Array = PackedFloat32Array()
var _vis_c: PackedInt32Array = PackedInt32Array()
var _cls_c: PackedByteArray = PackedByteArray()
var _bar_c: PackedByteArray = PackedByteArray()


func _init(content: ContentSet, net_defs: NetDefs = null) -> void:
	_content = content
	defs = net_defs if net_defs != null else NetDefs.new(content)
	var n: int = Roster.ENTITY_SLOTS
	var e: int = _row_of.resize(n) | _gen_c.resize(n) | _owner_c.resize(n) | _team_c.resize(n) | _fwd_c.resize(n) 			| _up_c.resize(n) | _rot_c.resize(n) | _hp_c.resize(n) | _hp01_c.resize(n) | _vis_c.resize(n) | _cls_c.resize(n) 			| _bar_c.resize(n)
	assert(e == OK)
	_row_of.fill(-1)
	_gen_c.fill(-1)


## Fills `frame` with the state of `world` at `tick` (call after SimWorld.step, before prepare_tick).
func fill(world: SimWorld, tick: int) -> void:
	var st: EntityStore = world.store()
	var view: SimView = world.view()
	var ps: ProjectileStore = world.projectiles()
	_proj.clear()
	for i: int in ps.live:
		if SnapshotFrame.replicated_kind(ps.kind[i]):
			var _p: bool = _proj.push_back(i)
	rows_entities = st.structures.size() + st.ships.size() + st.ground.size() + st.wrecks.size()
	if frame.count != rows_entities + _proj.size():
		frame.resize(rows_entities + _proj.size())
	frame.tick = tick
	_row_of.fill(-1)
	var r: int = 0
	r = _fill_list(st, view, st.structures, r)
	r = _fill_list(st, view, st.ships, r)
	r = _fill_list(st, view, st.ground, r)
	r = _fill_list(st, view, st.wrecks, r)
	for k: int in _proj.size():
		_fill_projectile(ps, _proj[k], r + k)


func _fill_list(st: EntityStore, view: SimView, list: PackedInt32Array, from: int) -> int:
	var r: int = from
	for s: int in list:
		_fill_entity(st, view, s, r)
		r += 1
	return r


func _fill_entity(st: EntityStore, view: SimView, s: int, r: int) -> void:
	var g: int = st.generation[s]
	var d: int = st.def_id[s]
	var team: int = st.team[s]
	if _gen_c[s] != g or _owner_c[s] != st.owner[s] or _team_c[s] != team:
		_new_entry(st, s, g, d, team)
	var f: Vector3 = st.fwd[s]
	var u: Vector3 = st.up[s]
	if f != _fwd_c[s] or u != _up_c[s]:
		_fwd_c[s] = f
		_up_c[s] = u
		var q: Quaternion = Basis(f.cross(u), u, -f).get_rotation_quaternion()
		_rot_c[s] = Vector4(q.x, q.y, q.z, q.w)
	var hp: float = st.hp[s]
	if hp != _hp_c[s]:
		_hp_c[s] = hp
		_hp01_c[s] = view.hp01(EntityId.make(s, g))
	var sim_flags: int = st.flags[s]
	var bits: int = Codec.FLAG_DOCKED if (sim_flags & EntityStore.F_DOCKED) != 0 else 0
	if _cls_c[s] != 0:
		bits |= ClassFlags.bit(defs, d, s, st.cargo[s], sim_flags, defs.dome[d] != 0 and view.shield01(EntityId.make(s, g)) > 0.0)
	var c: Vector4 = _rot_c[s]
	frame.set_entity(r, s, st.pos[s], st.vel[s], Quaternion(c.x, c.y, c.z, c.w), _hp01_c[s],
			Codec.make_flags(st.control_state[s], bits), team, st.ai_tag[s], false, _vis_c[s] | st.visible_mask[s])
	frame.gen[r] = g
	# N11 / A-156 on every row; a def without a barrel has elevation 0.0 in the view and barrel_byte -1 (no byte).
	var e: float = (view.shield01(EntityId.make(s, g)) if defs.dome[d] != 0 else view.barrel_elevation(EntityId.make(s, g))) if _bar_c[s] != 0 else 0.0
	frame.set_barrel(r, defs.barrel_byte(d, e))
	_row_of[s] = r


## A new generation, owner or team in slot `s`: the authoritative roster entry and every per-slot cache are refreshed.
func _new_entry(st: EntityStore, s: int, g: int, d: int, team: int) -> void:
	_gen_c[s] = g
	_owner_c[s] = st.owner[s]
	_team_c[s] = team
	var _a: bool = roster.add(s, g, d, st.owner[s] & 0xFF, team & 0xFF)
	_fwd_c[s] = Vector3.ZERO
	_up_c[s] = Vector3.ZERO
	_hp_c[s] = _HP_NONE
	_vis_c[s] = (1 << team) if team < SnapshotCodec.TEAM_MAX else 0
	var valid: bool = defs.valid(d)
	_cls_c[s] = 1 if valid and (defs.hauler[d] != 0 or defs.dome[d] != 0 or defs.kind_of(d, s) == NetSimView.K_WRECK) else 0
	_bar_c[s] = 1 if valid and defs.held_def[d] != 0 else 0


func _fill_projectile(ps: ProjectileStore, i: int, r: int) -> void:
	var id: int = ps.id_of(i)
	var s: int = EntityId.slot(id)
	var idx: int = Roster.index_of_slot(s)
	var def: int = DefRanges.PROJECTILE_BASE + ps.projectile_def[i]
	if not roster.has(idx) or roster.generation_of(idx) != EntityId.gen(id):
		var _a: bool = roster.add(idx, EntityId.gen(id), def, ps.owner[i], ps.team[i])
	frame.set_projectile(r, s, ps.kind[i], ps.pos[i], ps.vel[i], ps.team[i],
			_content.projectiles[ps.projectile_def[i]].gravity, ps.shooter[i], ps.target[i], EntityId.gen(id))
	frame.set_barrel(r, defs.barrel_byte(def, 0.0))


## Marks the rows of this tick's HIT targets as under fire (04 s3.4 C-BLIP state); call after `fill`.
func mark_under_fire(events: Array[SimEvent]) -> void:
	for e: SimEvent in events:
		if e.kind == SimEvent.Kind.HIT and not EntityId.is_projectile(e.a):
			var r: int = row_of_slot(EntityId.slot(e.a))
			if r >= 0 and frame.gen[r] == EntityId.gen(e.a):
				frame.under_fire[r] = 1


## The frame row of entity slot `s` this tick, -1 when absent (projectile slots: -1).
func row_of_slot(s: int) -> int:
	return _row_of[s] if s >= 0 and s < Roster.ENTITY_SLOTS else -1


## The live EntityId at roster index `i` this tick (entities and replicated projectiles), 0 when absent.
func id_at(i: int) -> int:
	if i < 0 or i >= Roster.CAPACITY or not roster.has(i):
		return EntityId.NULL_ID
	return EntityId.make(Roster.slot_of_index(i), roster.generation_of(i))


## The 15-byte pilot block of possessed unit `id` into `out` (04 s3.3); false when `id` is not a live ship. boost_state =
## PilotBlock.boost_byte(phase, remaining01): remaining01 is the active timer's remaining fraction while ACTIVE and
## LocalSimView.boost_cooldown01 while COOLDOWN, never below one 1/63 step there (so a client never reads READY's 0 mid-
## cooldown; GD-46 follow-up).
func pilot_block(world: SimWorld, id: int, out: PilotBlock) -> bool:
	var view: SimView = world.view()
	if not view.alive(id) or EntityId.is_projectile(id) or world.store().kind[EntityId.slot(id)] != EntityStore.K_SHIP:
		return false
	var sd: ShipDef = _content.ships[view.def_id(id) - DefRanges.SHIP_BASE]
	out.fuel_ds = roundi(view.fuel01(id) * sd.fuel_s * 10.0)
	out.ammo = view.ammo(id)
	out.bombs = view.bombs(id)
	out.rockets = view.rockets(id)
	out.hull = roundi(view.hp01(id) * float(sd.hp))
	out.incoming_rockets = view.incoming_rockets(id)
	var phase: int = view.boost_state(id)
	var rem: float = 0.0
	if phase == PilotBlock.Boost.ACTIVE and sd.boost_duration_s > 0.0:
		rem = world.store().boost_time[EntityId.slot(id)] / sd.boost_duration_s
	elif phase == PilotBlock.Boost.COOLDOWN:
		rem = maxf(view.boost_cooldown01(id), 1.0 / float(BOOST_STEPS))
	out.boost_state = PilotBlock.boost_byte(phase, rem)
	out.flip_cooldown = roundi(view.flip_cooldown01(id) * 255.0)
	out.dock_state = view.dock_state(id)
	out.towing = (world.store().flags[EntityId.slot(id)] & EntityStore.F_TETHERED) != 0   # a ship's F_TETHERED = it tows a wreck (cargo never sets it), R0 A-178
	var sp: Vector3 = view.service_progress(id)
	out.service_refuel = roundi(clampf(sp.x, 0.0, 1.0) * 255.0)
	out.service_rearm = roundi(clampf(sp.y, 0.0, 1.0) * 255.0)
	out.service_repair = roundi(clampf(sp.z, 0.0, 1.0) * 255.0)
	return true
