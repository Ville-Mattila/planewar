class_name AutoDock extends RefCounted
## Step-4 driver of `Assist.auto_dock` (GD-55; 05 s5.5 "Auto-dock assist"; R0 B.34 A-164): the sim-side owner of the per-player-slot
## landing record (S8 keeps `sim/steer` pure, so the state lives here next to `PilotTrack`). For the slot's possessed free
## ship holding DOCK it picks the pad, loads the slot's `LandingState`, calls `Assist.auto_dock` on the ship's entity input and
## stores the state back. The held-DOCK latch is not here: `Salvage.dock_spent(p)` (set at the hook, cleared in `claim_docks`)
## and `Salvage.dock_claimed(p)` both skip the player. State is saved (S4, FORMAT 19, end of the economy section).
## No Nodes, no RNG; every number from defs.

const _STATE: PackedStringArray = ["h_ship", "h_pad", "phase", "attempts", "abort", "flags", "bearing", "mark", "ga_dir", "integ"]
const _F_OFF: int = 1                                  ## LandingState.assist_off
const _F_NEAR: int = 2                                 ## LandingState.assist_near

var h_ship: PackedInt32Array = PackedInt32Array()      ## per player slot: ship EntityId the record belongs to, 0 none
var h_pad: PackedInt32Array = PackedInt32Array()       ## per player slot: the pad of the landing in progress, 0 none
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
	var e: int = h_ship.resize(n) | h_pad.resize(n) | phase.resize(n) | attempts.resize(n) | abort.resize(n) | flags.resize(n)
	e |= bearing.resize(n) | mark.resize(n) | ga_dir.resize(n) | integ.resize(n)
	assert(e == OK)
	for p: int in n:
		forget(p)


## Drops player `p`'s record (a new possessed ship, or none).
func forget(p: int) -> void:
	h_ship[p] = 0
	h_pad[p] = 0
	phase[p] = 0
	attempts[p] = 0
	abort[p] = 0
	flags[p] = 0
	bearing[p] = Vector3.ZERO
	mark[p] = Vector3.ZERO
	ga_dir[p] = Vector3.ZERO
	integ[p] = Vector3.ZERO


## Step 4, right after `AssistStep.run` (SimWorld composes, A-73): every possessed ship slot not under LINK_BRIDGE (those are
## `AssistStep`'s; the two are exclusive per player) goes to `step`; a possessed non-ship or a class without `BridgeParams` forgets.
func run(players: PlayerTable, inputs: InputSlots, bridge: Array[BridgeParams]) -> void:
	for p: int in PlayerTable.SLOTS:
		var id: int = players.possessed[p]
		if id == 0 or not _store.alive(id):
			continue
		var s: int = EntityId.slot(id)
		if s >= InputSlots.ENTITY_SLOTS or _store.overlay[s] == ControlMachine.Overlay.LINK_BRIDGE:
			continue
		var d: int = _store.def_id[s] - DefRanges.SHIP_BASE
		if _store.kind[s] != EntityStore.K_SHIP or d < 0 or d >= bridge.size() or bridge[d] == null:
			forget(p)
		elif (_store.flags[s] & (EntityStore.F_DOCKED | EntityStore.F_LANDED)) == 0:
			step(p, id, s, inputs, bridge[d])


## One tick for player `p`, possessed ship `id` in entity slot `s` (a free ship, not under LINK_BRIDGE, not DOCKED / LANDED,
## with class parameters `bp`). Reads the entity input, writes it back only when the assist acted; DOCK stays in the slot
## (the W12 edge is read against it). Acting ticks are `PilotTrack.note_assist` ticks. A player whose press claimed a wreck
## this tick, or whose held press hooked one (the Salvage latch), is skipped.
func step(p: int, id: int, s: int, inputs: InputSlots, bp: BridgeParams) -> void:
	if h_ship[p] != id:
		forget(p)
		h_ship[p] = id
	inputs.read_entity(s, _in)
	if (_in.buttons & PilotInput.DOCK) == 0:
		if phase[p] != 0 or flags[p] != 0 or h_pad[p] != 0:
			_load(p)
			_ls.release()
			_save(p)
			h_pad[p] = 0
		return
	if _salvage.dock_claimed(p) or _salvage.dock_spent(p) or bp.landing == null:
		return
	_load(p)
	if not _pick_pad(p, s):
		_save(p)
		return
	Assist.ship_snapshot(_ship, _store.fwd[s], _store.up[s], _store.pos[s], _store.vel[s], _terrain.height_at(_store.pos[s]), bp)
	var acted: bool = Assist.auto_dock(_ls, _ship, _pad, bp.landing, bp.gains, bp.gains.common.auto_dock_radius_m,
		bp.gains.common.auto_dock_latch_mult, _in)
	_save(p)
	if acted:
		inputs.set_entity(s, _in)
		_docking.pilots.note_assist(s)


# The pad of the landing: an engaged landing keeps its own pad and gives up (`assist_off`, PAD_INVALID: steer contract "the pad
# lost sets assist_off until DOCK is released") when that pad is gone, never moving to another; a landing not yet engaged
# takes the nearest friendly finished service pad by horizontal distance in its frame (busy ones included: they flag `busy`).
# False (nothing to do) when there is no pad or the landing gave up.
func _pick_pad(p: int, s: int) -> bool:
	var pad: int = h_pad[p]
	if _ls.phase >= LandingController.Phase.TRANSITION:
		if pad == 0 or not _store.alive(pad):
			_ls.assist_off = true
			_ls.abort_reason = LandingController.Abort.PAD_INVALID
			h_pad[p] = 0
			return false
	else:
		pad = _nearest_pad(s)
	if pad == 0:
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
		if phase[p] > LandingController.Phase.DONE or abort[p] > LandingController.Abort.GLIDE or flags[p] > (_F_OFF | _F_NEAR):
			return false
		if h_ship[p] < 0 or h_pad[p] < 0 or (h_ship[p] == 0 and (phase[p] != 0 or h_pad[p] != 0)):
			return false
	return true
