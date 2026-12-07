class_name TowFollow extends RefCounted
## The tow tether's follow motion (GD-37; R0 C3-17, B.20 A-104; 03 s5.7), step 5 after the ships moved (`Salvage.follow`).
## A wreck with F_TETHERED whose `link` is a live ship is pulled onto that ship's anchor: `tether_len_m` behind and
## `tether_drop_m` below its centre in the body frame (the sim has no hardpoints: `HP_Tether` is the ship's centre), one more
## `tether_len_m` back for each lower wreck slot already towed by the same ship (the wreck's attach slot is its rank in
## ascending wreck-slot order among the wrecks linked to the ship, derived each pass, never stored). The wreck's own `pos` /
## `vel` follow the anchor through the exact critically damped spring of time constant `tether_tau_s` (the anchor's velocity
## is `vel + rates x offset`, so a steady turn leaves no lag), and it takes the ship's `fwd` / `up`. No collision, no RNG, no
## saved state: `pos`, `vel`, `link`, `flags` are the S4 state already. Hooking, release and delivery are `Salvage`'s.

var _store: EntityStore
var _defs: WorldDefs
var _rank: PackedByteArray = PackedByteArray()      ## scratch, per main slot: wrecks of that ship seen so far this pass
var _used: bool = false                             ## scratch: `_rank` has non-zero entries to clear


func _init(store: EntityStore, defs: WorldDefs) -> void:
	_store = store
	_defs = defs
	var _r: int = _rank.resize(EntityId.WRECK_SLOT_MIN)
	_rank.fill(0)


## Where a wreck cut loose at `p` rests: the terrain surface point on its radial (a towed wreck may hang in the air or sit
## under the ground, it collides with nothing).
static func rest_pos(terrain: Terrain, p: Vector3) -> Vector3:
	return terrain.surface_point(p)


## One tick (`dt` s) of every towed wreck, in ascending wreck-slot order.
func step(dt: float) -> void:
	var c: FlightCommonDef = _defs.common
	if _store.wrecks.is_empty() or c == null or c.tether_tau_s <= 0.0:
		return
	if _used:
		_rank.fill(0)                                  # one memset; no per-tick buffer growth (perf rule 2)
		_used = false
	var omega: float = 1.0 / c.tether_tau_s
	var decay: float = exp(-omega * dt)
	for w: int in _store.wrecks:
		if (_store.flags[w] & EntityStore.F_TETHERED) == 0 or not _store.alive(_store.link[w]):
			continue
		var h: int = EntityId.slot(_store.link[w])
		if h >= EntityId.WRECK_SLOT_MIN or _store.kind[h] != EntityStore.K_SHIP:
			continue
		var r: int = _rank[h]
		_rank[h] = r + 1
		_used = true
		_pull(w, h, c.tether_len_m * float(r + 1), c.tether_drop_m, omega, decay, dt)


# Exact critically damped step for relative offset x and relative velocity u against an anchor moving at constant `av`:
# x' = (x + (u + w x) dt) e^(-w dt), u' = (u - w (u + w x) dt) e^(-w dt).
func _pull(w: int, h: int, back: float, drop: float, omega: float, decay: float, dt: float) -> void:
	var f: Vector3 = _store.fwd[h]
	var u: Vector3 = _store.up[h]
	var rt: Vector3 = _store.rates[h]
	var off: Vector3 = -f * back - u * drop
	var av: Vector3 = _store.vel[h] + (f.cross(u) * rt.x + u * rt.y + f * rt.z).cross(off)
	var anchor: Vector3 = _store.pos[h] + off
	var x: Vector3 = _store.pos[w] - (anchor - av * dt)
	var v: Vector3 = _store.vel[w] - av
	var j: Vector3 = v + x * omega
	_store.pos[w] = anchor + (x + j * dt) * decay
	_store.vel[w] = av + (v - j * (omega * dt)) * decay
	_store.fwd[w] = f
	_store.up[w] = u
	_store.dirty[w] |= EntityStore.DIRTY_POSE
