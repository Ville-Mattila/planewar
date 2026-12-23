class_name PredictStep extends RefCounted
## One predicted tick of the possessed ship, the server's step 4 + step 5 for that ship and nothing else (04 s5.2, R0 B.5):
## the W12 DOCK claim (A-165: `Assist.dock_pick` over the free wrecks `NetSimView` reports), the auto-dock substitution
## (`Assist.auto_dock`, mirroring `AutoDock.step`: pad pick, `Assist.ship_snapshot`, the scratch input written back only
## when the assist acted) and `Kinematics.step_ship` with the caller's `rate_mult` (R0 A-178). No fuel burn-out (the
## pilot block's empty tank zeroes thrust, 04 s5.2), no collisions, no damage. Parameters come from the same
## `ContentSet` the server loads: the owner's doctrine-resolved ShipDef (`set_doctrine`), `BridgeParams.table` for the
## landing law, `economy.salvage_hook_m`. Pads and wrecks are read from the sampled `NetSimView`; `busy` is the
## server's rule over TEAM_DETAIL's pad occupant and queue head (NET-39). The pad pose is the server's exact one, recovered
## from the wire position by `PadPose` (cached per pad id). No allocation on a tick without DOCK held.

const PHASE_TRANSITION: int = 4             ## LandingController.Phase.TRANSITION (pinned by test_predict_parts.gd)
const ABORT_PAD_INVALID: int = 3            ## LandingController.Abort.PAD_INVALID (pinned)
const SLOTS: int = 8
const RESCAN_TICKS: int = 30                ## the pad / ship roster scan is redone at least once a second
const EXACT_CACHE: int = 32                 ## pads whose exact pose is remembered (cleared when full)

var view: NetSimView
var terrain: Terrain = null
var content: ContentSet = null
var def: ShipDef = null                     ## the bound ship's doctrine-resolved def, null = cannot predict
var bridge: BridgeParams = null             ## its class's BridgeParams (landing law), null = no auto-dock
var dt: float = 1.0 / 30.0
var reach_m: float = 0.0                    ## economy.salvage_hook_m
var own: int = 0                            ## bound EntityId
var team: int = 0
var landing: LandingState = LandingState.new()   ## loaded / saved by Prediction around `substitute`
var pad_id: int = 0                         ## the landing's pad (AutoDock.h_pad)
var _doctrine: PackedInt32Array = PackedInt32Array()   # per slot: content.doctrines index, DOCTRINE_HIDDEN = base
var _resolved: Array[ResolvedDefs] = []
var _bridge: Array[BridgeParams] = []
var _ship: ShipSnapshot = ShipSnapshot.new()
var _pad: PadSnapshot = PadSnapshot.new()
var _in: PilotInput = PilotInput.new()
var _ids: PackedInt64Array = PackedInt64Array()
var _pos: PackedVector3Array = PackedVector3Array()
var _pads: PackedInt32Array = PackedInt32Array()       # refresh(): the team's service pads in the sampled view
var _pad_at: PackedVector3Array = PackedVector3Array()
var _parked: PackedVector3Array = PackedVector3Array() # refresh(): other ships DOCKED (a pad's occupant)
var _stale: bool = true                                # the caches above predate the last NetSimView.sample
var _pose: PadPose = PadPose.new()
var _exact_ids: PackedInt64Array = PackedInt64Array()  # pad EntityId -> exact position (PadPose), structures never move
var _exact_p: PackedVector3Array = PackedVector3Array()
var _scan_s: PackedInt32Array = PackedInt32Array()     # roster scan: service-pad structures (any team) and ships
var _scan_k: PackedInt32Array = PackedInt32Array()
var _scan_count: int = -1                              # roster.count() at the scan
var _scan_age: int = 0


func _init(net_view: NetSimView) -> void:
	view = net_view
	var _a: int = _doctrine.resize(SLOTS)
	var _b: int = _resolved.resize(SLOTS)
	_doctrine.fill(Protocol.DOCTRINE_HIDDEN)


func configure(c: ContentSet, t: Terrain) -> void:
	content = c
	terrain = t
	_pose.terrain = t
	var _n: int = _exact_ids.resize(0) | _exact_p.resize(0)
	_resolved.fill(null)
	if c == null or c.rules == null:
		return
	dt = 1.0 / float(maxi(c.rules.tick_hz, 1))
	reach_m = c.economy.salvage_hook_m if c.economy != null else 0.0
	_bridge = BridgeParams.table(c, c.rules, c.rules.tick_hz)


## Player `slot`'s doctrine as the WELCOME player table carries it (an index into content.doctrines; DOCTRINE_HIDDEN or
## out of range = base defs). The server resolves each owner's defs with it (WorldDefs.resolve).
func set_doctrine(slot: int, doctrine: int) -> void:
	if slot >= 0 and slot < SLOTS and _doctrine[slot] != doctrine:
		_doctrine[slot] = doctrine
		_resolved[slot] = null


## Binds ship `entity` of def `def_id`, owned by `owner` on `team_id`; false when it is not a ship def this content knows.
func bind(entity: int, def_id: int, owner: int, team_id: int) -> bool:
	def = null
	bridge = null
	own = entity
	team = team_id
	var k: int = def_id - DefRanges.SHIP_BASE
	if content == null or terrain == null or k < 0 or k >= content.ships.size():
		return false
	var r: ResolvedDefs = _defs_of(owner)
	def = r.ships[k] if r != null and k < r.ships.size() else content.ships[k]
	bridge = _bridge[k] if k < _bridge.size() else null
	landing.reset()
	pad_id = 0
	return true


## Once per tick after NetSimView.sample: marks the pad caches stale. The first pad pick of the tick rebuilds them (the
## team's service pads, the other DOCKED ships) from a roster scan that is redone only when the roster count changes or
## every RESCAN_TICKS (NetSimView.structures() walks all 1,536 entity indices, ~0.7 ms), so a tick without DOCK costs
## nothing and an auto-dock tick reads a handful of entries.
func refresh() -> void:
	_stale = true
	_scan_age += 1


func _rebuild() -> void:
	_stale = false
	if view.roster.count() != _scan_count or _scan_age >= RESCAN_TICKS:
		_scan()
	var _n: int = _pads.resize(0) | _pad_at.resize(0) | _parked.resize(0)
	for k: int in _scan_s.size():
		var s: int = _scan_s[k]
		if not view.alive(s):
			continue
		if _scan_k[k] == 0 and view.team(s) == team:
			var _a: bool = _pads.push_back(s)
			_a = _pad_at.push_back(view.pos(s))
		elif _scan_k[k] == 1 and s != own and (view.flags(s) & NetSimView.F_DOCKED) != 0:
			var _b: bool = _parked.push_back(view.pos(s))


func _scan() -> void:
	_scan_count = view.roster.count()
	_scan_age = 0
	var _n: int = _scan_s.resize(0) | _scan_k.resize(0)
	for s: int in view.structures():
		if pad_radius(view.def_id(s)) > 0.0:
			var _a: bool = _scan_s.push_back(s)
			_a = _scan_k.push_back(0)
	for s: int in view.ships():
		var _b: bool = _scan_s.push_back(s)
		_b = _scan_k.push_back(1)


## A-165: the wreck a DOCK edge at this state claims: a free tow slot (the def's tow_slots against the wrecks linked to
## the ship, at least one while the pilot block reports TOWING), then the nearest free (TETHERED clear) wreck within
## salvage_hook_m, lowest slot on a tie. 0 = no claim.
func claim(st: ShipState, towing: bool) -> int:
	if def == null or def.tow_slots <= 0:
		return 0
	var wrecks: PackedInt32Array = view.wrecks()
	if wrecks.is_empty():
		return 0
	var towed: int = 0
	var _n: int = _ids.resize(0) | _pos.resize(0)
	for w: int in wrecks:
		if view.link(w) == own:
			towed += 1
		elif (view.flags(w) & NetSimView.F_TETHERED) == 0:
			var _a: bool = _ids.push_back(w)
			_a = _pos.push_back(view.pos(w))
	if maxi(towed, 1 if towing else 0) >= def.tow_slots:
		return 0
	return Assist.dock_pick(st.p, _ids, _pos, reach_m)


## Step 4 for the ship (AutoDock.step on the loaded `landing`): `inp` is overwritten only when the assist acted; `skip`
## = the tick's DOCK claim or the held-press latch (Salvage.dock_claimed / dock_spent). True when the assist acted.
func substitute(st: ShipState, inp: PilotInput, skip: bool) -> bool:
	if (inp.buttons & PilotInput.DOCK) == 0:
		if landing.phase != 0 or landing.assist_off or landing.assist_near or pad_id != 0:
			landing.release()
			pad_id = 0
		return false
	if skip or bridge == null or bridge.landing == null:
		return false
	if not _pick_pad(st):
		return false
	Assist.ship_snapshot(_ship, st.fwd, st.up, st.p, st.v, terrain.height_at(st.p), bridge)
	copy_input(inp, _in)
	var common: FlightCommonDef = bridge.gains.common
	var acted: bool = Assist.auto_dock(landing, _ship, _pad, bridge.landing, bridge.gains, common.auto_dock_radius_m,
			common.auto_dock_latch_mult, _in)
	if acted:
		copy_input(_in, inp)
	return acted


## Step 5 for the ship: `rate_mult` set before the call (R0 A-178); the tank reads full unless the pilot block reported it
## empty, so the burn-out itself is never predicted (04 s5.2).
func step(st: ShipState, inp: PilotInput, rate_mult: float, fuel_empty: bool) -> void:
	st.rate_mult = rate_mult
	st.fuel = 0.0 if fuel_empty else def.fuel_s
	var _r: ShipState = Kinematics.step_ship(st, inp, def, content.flight_common, content.rules, terrain, dt)


# AutoDock._pick_pad: an engaged landing keeps its pad (gives up when it is gone); otherwise the nearest friendly pad
# by horizontal distance in its frame, above its plane.
func _pick_pad(st: ShipState) -> bool:
	var pad: int = pad_id
	if landing.phase >= PHASE_TRANSITION:
		if pad == 0 or not view.alive(pad):
			landing.assist_off = true
			landing.abort_reason = ABORT_PAD_INVALID
			pad_id = 0
			return false
	else:
		pad = _nearest_pad(st.p)
	if pad == 0:
		pad_id = 0
		return false
	pad_id = pad
	_pad.p = exact_pos(pad)
	_pad.n = _pad.p.normalized()                # Build.stamp: up = pos.normalized() exactly
	_pad.radius_m = pad_radius(view.def_id(pad))
	_pad.valid = true
	_pad.busy = _busy(pad)
	_pad.threat = false
	return true


func _nearest_pad(at: Vector3) -> int:
	var best: int = 0
	var best_d2: float = INF
	if _stale:
		_rebuild()
	for k: int in _pads.size():
		var c: Vector3 = _pad_at[k]
		var n: Vector3 = c.normalized()
		var rel: Vector3 = at - c
		var h: float = rel.dot(n)
		var d2: float = rel.length_squared() - h * h
		if h > 0.0 and d2 < best_d2:
			best_d2 = d2
			best = _pads[k]
	return best


## The server's exact position of structure `pad` (PadPose over its wire position and def footprint), cached per id.
func exact_pos(pad: int) -> Vector3:
	var k: int = _exact_ids.find(pad)
	if k >= 0:
		return _exact_p[k]
	var q: Vector3 = view.pos(pad)
	var d: int = view.def_id(pad) - DefRanges.STRUCTURE_BASE
	if content == null or d < 0 or d >= content.structures.size() or content.structures[d].footprint.size() != 2:
		return q
	var fp: PackedInt32Array = content.structures[d].footprint
	var p: Vector3 = _pose.exact(q, fp[0], fp[1])
	if _exact_ids.size() >= EXACT_CACHE:
		var _n: int = _exact_ids.resize(0) | _exact_p.resize(0)
	var _a: bool = _exact_ids.push_back(pad)
	_a = _exact_p.push_back(p)
	return p


## Service pad radius of structure def `d` (WorldDefs.pad_radius_by_def), 0.0 for anything without a pad.
func pad_radius(d: int) -> float:
	var k: int = d - DefRanges.STRUCTURE_BASE
	if content == null or k < 0 or k >= content.structures.size():
		return 0.0
	var sd: StructureDef = content.structures[k]
	return sd.pad_radius_m if sd.pads > 0 else 0.0


# The server's rule (AutoDock._pick_pad): another ship is the occupant or heads the queue (TEAM_DETAIL pads). A ship seen
# DOCKED inside the pad's radius counts too: it is the occupant before the next TEAM_DETAIL says so.
func _busy(pad: int) -> bool:
	var occ: int = view.pad_occupant(pad)
	var queue: PackedInt32Array = view.pad_queue(pad)
	var head: int = queue[0] if not queue.is_empty() else 0
	return (occ != 0 and occ != own) or (head != 0 and head != own) or _occupied()


# Another ship DOCKED inside the pad's radius (the pad's occupant as the sampled frames show it).
func _occupied() -> bool:
	var c: Vector3 = _pad.p
	var r: float = _pad.radius_m
	if _stale:
		_rebuild()
	for q: Vector3 in _parked:
		if q.distance_squared_to(c) <= r * r:
			return true
	return false


func _defs_of(owner: int) -> ResolvedDefs:
	var o: int = owner if owner >= 0 and owner < SLOTS else -1
	if o < 0:
		return null
	if _resolved[o] == null:
		var c: ContentSet = content
		var d: DoctrineDef = c.doctrines[_doctrine[o]] if _doctrine[o] < c.doctrines.size() else null
		_resolved[o] = DoctrineResolver.resolve(d, c.ships, c.ground_units, c.structures, c.weapons, c.projectiles)
	return _resolved[o]


## Copies pilot input `a` into `b` (no allocation).
static func copy_input(a: PilotInput, b: PilotInput) -> void:
	b.thrust = a.thrust
	b.pitch = a.pitch
	b.yaw = a.yaw
	b.roll = a.roll
	b.buttons = a.buttons


static func neutral(p: PilotInput) -> void:
	p.thrust = 0.0
	p.pitch = 0.0
	p.yaw = 0.0
	p.roll = 0.0
	p.buttons = 0
