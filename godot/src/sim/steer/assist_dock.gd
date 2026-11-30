class_name AssistDock extends RefCounted
## Step-4 driver of `Assist.auto_dock` (GD-55; 05 s5.5 "Auto-dock assist"; R0 B.20 A-108 and PM-07's ruling on a held DOCK
## after a hook): for the player slot's possessed ship holding DOCK it picks the pad, loads the slot's `LandingState`,
## calls `Assist.auto_dock` on the ship's entity input and stores the state back. Per player slot (<= 8) it keeps the
## ship being followed, the pad, the landing memory and `spent`: a DOCK press that claimed a wreck (`Salvage.dock_claimed`)
## is consumed, so auto-dock stays off while that press stays held (the next press is a fresh edge). State is saved (S4,
## FORMAT 19). No Nodes, no RNG; every number from defs.

const _STATE: PackedStringArray = ["h_ship", "h_pad", "spent", "phase", "attempts", "abort", "flags", "bearing", "mark",
	"ga_dir", "integ"]
const _F_OFF: int = 1                                  ## LandingState.assist_off
const _F_NEAR: int = 2                                 ## LandingState.assist_near

var h_ship: PackedInt32Array = PackedInt32Array()      ## per player slot: ship EntityId the record belongs to, 0 none
var h_pad: PackedInt32Array = PackedInt32Array()       ## per player slot: the pad of the landing in progress, 0 none
var spent: PackedByteArray = PackedByteArray()         ## per player slot: 1 = this held DOCK claimed a wreck
var phase: PackedByteArray = PackedByteArray()         ## LandingState.phase
var attempts: PackedByteArray = PackedByteArray()
var abort: PackedByteArray = PackedByteArray()
var flags: PackedByteArray = PackedByteArray()         ## _F_OFF | _F_NEAR
var bearing: PackedVector3Array = PackedVector3Array()
var mark: PackedVector3Array = PackedVector3Array()
var ga_dir: PackedVector3Array = PackedVector3Array()
var integ: PackedVector3Array = PackedVector3Array()   ## LandingState.integ in x, y

var _store: EntityStore
var _defs: WorldDefs
var _terrain: Terrain
var _salvage: Salvage
var _docking: Docking
var _in: PilotInput = PilotInput.new()
var _ls: LandingState = LandingState.new()
var _ship: ShipSnapshot = ShipSnapshot.new()
var _pad: PadSnapshot = PadSnapshot.new()


func _init(store: EntityStore, defs: WorldDefs, terrain: Terrain, salvage: Salvage, docking: Docking) -> void:
	_store = store
	_defs = defs
	_terrain = terrain
	_salvage = salvage
	_docking = docking
	var n: int = PlayerTable.SLOTS
	var e: int = h_ship.resize(n) | h_pad.resize(n) | spent.resize(n) | phase.resize(n) | attempts.resize(n) | abort.resize(n)
	e |= flags.resize(n) | bearing.resize(n) | mark.resize(n) | ga_dir.resize(n) | integ.resize(n)
	assert(e == OK)
	for p: int in n:
		forget(p)


## Drops player `p`'s record (a new possessed ship, or none).
func forget(p: int) -> void:
	h_ship[p] = 0
	h_pad[p] = 0
	spent[p] = 0
	phase[p] = 0
	attempts[p] = 0
	abort[p] = 0
	flags[p] = 0
	bearing[p] = Vector3.ZERO
	mark[p] = Vector3.ZERO
	ga_dir[p] = Vector3.ZERO
	integ[p] = Vector3.ZERO


## One tick for player `p`, possessed ship `id` in entity slot `s` (a free ship, not under LINK_BRIDGE, not DOCKED / LANDED,
## with class parameters `bp`). Reads the entity input, writes it back only when the assist acted; DOCK stays in the slot
## (the W12 edge is read against it). Acting ticks are `PilotTrack.note_assist` ticks.
func step(p: int, id: int, s: int, inputs: InputSlots, bp: BridgeParams) -> void:
	if h_ship[p] != id:
		forget(p)
		h_ship[p] = id
	inputs.read_entity(s, _in)
	if (_in.buttons & PilotInput.DOCK) == 0:
		spent[p] = 0
		if phase[p] != 0 or flags[p] != 0 or h_pad[p] != 0:
			_load(p)
			_ls.release()
			_save(p)
			h_pad[p] = 0
		return
	if _salvage.dock_claimed(p):
		spent[p] = 1
	if spent[p] != 0 or bp.landing == null:
		return
	_load(p)
	if not _pick_pad(p, s):
		_save(p)
		return
	_fill_ship(s, bp)
	var acted: bool = Assist.auto_dock(_ls, _ship, _pad, bp.landing, bp.gains, bp.gains.common.auto_dock_radius_m,
		bp.gains.common.auto_dock_latch_mult, _in)
	_save(p)
	if acted:
		inputs.set_entity(s, _in)
		_docking.pilots.note_assist(s)


# The pad of the landing: the one in progress while it lives, else the nearest friendly finished service pad by horizontal
# distance in its frame. False (nothing to do) when the landing is engaged on a pad that is gone (auto-dock gives up) or
# there is no pad.
func _pick_pad(p: int, s: int) -> bool:
	var engaged: bool = _ls.phase >= LandingController.Phase.TRANSITION
	var pad: int = h_pad[p]
	if pad == 0 or not _store.alive(pad) or not engaged:
		pad = _nearest_pad(s)
	if pad == 0:
		if engaged:
			_ls.assist_off = true
		h_pad[p] = 0
		return false
	h_pad[p] = pad
	var ps: int = EntityId.slot(pad)
	_pad.p = _store.pos[ps]
	_pad.n = _store.up[ps]
	_pad.radius_m = _defs.pad_radius_by_def[_store.def_id[ps]]
	_pad.valid = true
	var occ: int = PadQueries.occupant(_store, _defs, pad)
	var head: int = _docking.queue.head(pad)
	var me: int = _store.id_of(s)
	_pad.busy = (occ != 0 and occ != me) or (head != 0 and head != me)
	_pad.threat = false
	return true


func _nearest_pad(s: int) -> int:
	var at: Vector3 = _store.pos[s]
	var tm: int = _store.team[s]
	var best: int = 0
	var best_d2: float = INF
	for t: int in _store.structures:
		if _store.team[t] != tm or (_store.flags[t] & EntityStore.F_BUILDING) != 0 or not PadQueries.serves(_store, _defs, t):
			continue
		var n: Vector3 = _store.up[t]
		var rel: Vector3 = at - _store.pos[t]
		var h: float = rel.dot(n)
		var d2: float = rel.length_squared() - h * h
		if h > 0.0 and d2 < best_d2:
			best_d2 = d2
			best = _store.id_of(t)
	return best


func _fill_ship(s: int, bp: BridgeParams) -> void:
	var f: Vector3 = _store.fwd[s]
	var u: Vector3 = _store.up[s]
	var at: Vector3 = _store.pos[s]
	_ship.b = Basis(f.cross(u), u, -f)
	_ship.p = at
	_ship.v = _store.vel[s]
	_ship.a_thrust = bp.ship.a_thrust * Kinematics.ceiling_efficiency(at.length() - Sphere.PLANET_RADIUS, bp.rules)
	_ship.eff_fade_start = bp.gains.common.eff_fade_start
	_ship.bounding_radius = bp.ship.bounding_radius
	_ship.v_cruise = bp.ship.v_cruise
	_ship.ground_h = _terrain.height_at(at)
	_ship.lift_mps = 0.0
	_ship.tti_s = INF


func _load(p: int) -> void:
	_ls.phase = phase[p]
	_ls.attempts = attempts[p]
	_ls.abort_reason = abort[p]
	_ls.bearing = bearing[p]
	_ls.mark = mark[p]
	_ls.ga_dir = ga_dir[p]
	var iv: Vector3 = integ[p]
	_ls.integ = Vector2(iv.x, iv.y)
	_ls.assist_off = (flags[p] & _F_OFF) != 0
	_ls.assist_near = (flags[p] & _F_NEAR) != 0


func _save(p: int) -> void:
	phase[p] = _ls.phase
	attempts[p] = mini(_ls.attempts, 255)
	abort[p] = _ls.abort_reason
	bearing[p] = _ls.bearing
	mark[p] = _ls.mark
	ga_dir[p] = _ls.ga_dir
	integ[p] = Vector3(_ls.integ.x, _ls.integ.y, 0.0)
	flags[p] = (_F_OFF if _ls.assist_off else 0) | (_F_NEAR if _ls.assist_near else 0)


func write_state(buf: StreamPeerBuffer) -> void:
	StateIO.put_props(buf, self, _STATE)


func read_state(buf: StreamPeerBuffer) -> bool:
	if not (StateIO.get_props(buf, self, _STATE) and StateIO.sizes_ok(self, _STATE, PlayerTable.SLOTS)):
		return false
	for p: int in PlayerTable.SLOTS:
		if phase[p] > LandingController.Phase.DONE or spent[p] > 1 or flags[p] > (_F_OFF | _F_NEAR):
			return false
	return true
