class_name ShotTracker extends RefCounted
## Client side of PROJECTILE_BATCH (R0 C2-35): decodes a batch, drops duplicates by (shooter, seed, tick) so the
## re-sent batch never spawns a shot twice, and keeps the live shots: spawn tick, quantised direction, flak burst
## tick (spawn tick + fuse). The session spawns the presentation projectile from the shooter's interpolated state
## with `Kinematics.step_projectile` (NET-17); `take_due_bursts` names the flak shells whose fuse tick has come and
## `remove_hit` retires a shot named by a HIT event (shooter + seed). Not a hot path: a Dictionary holds the keys.
## Channel 2 is unsequenced (R0 A-192): the key memory covers KEY_KEEP_TICKS behind the newest accepted batch tick, and a
## batch older than that is dropped (`late`). Both use that one reference, never the client clock, so a late copy and a
## backlog released after a stall spawn nothing twice.

const KEY_KEEP_TICKS: int = 8
const MAX_LIVE: int = 1024
const HIT_KEEP_TICKS: int = 150            ## a HIT names shots spawned at most this long before it (the longest life, flak)
const HIT_MEMORY: int = 64                 ## HITs remembered for a batch that arrives after its HIT (channel 3 vs 2)

var shooter: PackedInt32Array = PackedInt32Array()
var weapon_slot: PackedInt32Array = PackedInt32Array()
var seed_byte: PackedInt32Array = PackedInt32Array()
var yaw_q: PackedInt32Array = PackedInt32Array()
var pitch_q: PackedInt32Array = PackedInt32Array()
var spawn_tick: PackedInt32Array = PackedInt32Array()
var burst_tick: PackedInt32Array = PackedInt32Array()      # -1 for slugs and rail slugs
var end_tick: PackedInt32Array = PackedInt32Array()        # render tick the shot is gone (range or HIT), -1 unset
var flying: PackedByteArray = PackedByteArray()            # 1 once `launch` placed it
var origin: PackedVector3Array = PackedVector3Array()      # world position at spawn_tick
var velocity: PackedVector3Array = PackedVector3Array()    # world m/s, straight
var team: PackedInt32Array = PackedInt32Array()            # the shooter's team at launch (it may leave the roster)
var tested: PackedInt32Array = PackedInt32Array()          # last tick NetGround found the shot above ground
var sampled_to: PackedInt32Array = PackedInt32Array()      # NetGround samples every tick up to here
var duplicates: int = 0
var rejected: int = 0
var late: int = 0                                           # batches dropped as older than the key memory
var _seen: Dictionary[int, int] = {}                        # key -> tick
var _newest: int = -1                                       # newest accepted batch tick
var _scratch: ShotBuffer = ShotBuffer.new()
var _hits: PackedInt32Array = PackedInt32Array()           # (attacker ref, seed, tick) rows, oldest first


func count() -> int:
	return shooter.size()


## Decodes and registers one PROJECTILE_BATCH. Returns the number of NEW shots, or -1 for a malformed packet
## (counted in `rejected`, nothing registered). A batch older than the key memory gives 0 (counted in `late`). The
## caller's clock does not decide what is a duplicate (R0 A-192).
func accept(bytes: PackedByteArray, _now_tick: int) -> int:
	if ProjectileBatch.decode(bytes, _scratch) < 0:
		rejected += 1
		return -1
	if _scratch.tick < _newest - KEY_KEEP_TICKS:
		late += 1
		return 0
	_newest = maxi(_newest, _scratch.tick)
	var fresh: int = 0
	for i: int in _scratch.count:
		var key: int = _scratch.shooter[i] | (_scratch.seed_byte[i] << 16) | (_scratch.tick << 24)
		if _seen.has(key):
			duplicates += 1
			continue
		if shooter.size() >= MAX_LIVE:
			continue
		_seen[key] = _scratch.tick
		_register(i)
		fresh += 1
	_prune_keys()
	return fresh


func _register(i: int) -> void:
	var _a0: bool = shooter.append(_scratch.shooter[i])
	var _a1: bool = weapon_slot.append(_scratch.weapon_slot[i])
	var _a2: bool = seed_byte.append(_scratch.seed_byte[i])
	var _a3: bool = yaw_q.append(_scratch.yaw_q[i])
	var _a4: bool = pitch_q.append(_scratch.pitch_q[i])
	var _a5: bool = spawn_tick.append(_scratch.tick)
	var _a6: bool = burst_tick.append(-1 if _scratch.fuse[i] < 0 else _scratch.tick + _scratch.fuse[i])
	var _a7: bool = end_tick.append(_remembered_hit(_scratch.shooter[i], _scratch.seed_byte[i], _scratch.tick))
	var _a8: bool = flying.append(0)
	var _a9: bool = origin.append(Vector3.ZERO)
	var _b0: bool = velocity.append(Vector3.ZERO)
	var _b1: bool = team.append(-1)
	var _b2: bool = tested.append(_scratch.tick)
	var _b3: bool = sampled_to.append(_scratch.tick)


## The tick of a remembered HIT that names a shot of (attacker, seed) spawned at `spawn`, else -1.
func _remembered_hit(attacker_ref: int, seed_value: int, spawn: int) -> int:
	for r: int in range(0, _hits.size(), 3):
		if _hits[r] == attacker_ref and _hits[r + 1] == seed_value and _names(_hits[r + 2], spawn):
			return _hits[r + 2]
	return -1


static func _names(hit: int, spawn: int) -> bool:
	return hit >= spawn and hit - spawn <= HIT_KEEP_TICKS


## Places live shot `i`: its world position at spawn_tick, its constant velocity and the shooter's team.
func launch(i: int, at: Vector3, v: Vector3, shooter_team: int) -> void:
	origin[i] = at
	velocity[i] = v
	team[i] = shooter_team
	flying[i] = 1


## Shot `i` is gone from render tick `at_tick` on; the earliest end wins.
func end_at(i: int, at_tick: int) -> void:
	end_tick[i] = at_tick if end_tick[i] < 0 else mini(end_tick[i], at_tick)


## Removes every shot whose end the render tick has reached.
func retire(render_tick: float) -> void:
	var i: int = shooter.size() - 1
	while i >= 0:
		if end_tick[i] >= 0 and render_tick >= float(end_tick[i]):
			_remove_at(i)
		i -= 1


## Appends the indices of flak shells whose burst tick is `now_tick` or earlier to `out`, and removes them.
func take_due_bursts(now_tick: int, out: PackedInt32Array) -> void:
	var i: int = shooter.size() - 1
	while i >= 0:
		if burst_tick[i] >= 0 and burst_tick[i] <= now_tick:
			var _a: bool = out.append(shooter[i] | (seed_byte[i] << 16))
			_remove_at(i)
		i -= 1


## Retires the live shot named by a HIT (attacker roster index + seed). True when one was found. Without `at_tick` it
## goes now. With the HIT's tick (the render time is behind it) the newest matching shot ends there (`retire`), and the
## HIT is remembered for a copy of the batch that arrives after it.
func remove_hit(attacker_ref: int, seed_value: int, at_tick: int = -1) -> bool:
	if at_tick >= 0:
		if _hits.size() >= HIT_MEMORY * 3:
			_hits = _hits.slice(3)
		var _a: bool = _hits.append(attacker_ref)
		var _b: bool = _hits.append(seed_value)
		var _c: bool = _hits.append(at_tick)
	var i: int = shooter.size() - 1
	while i >= 0:
		if shooter[i] == attacker_ref and seed_byte[i] == seed_value and (at_tick < 0 or _names(at_tick, spawn_tick[i])):
			if at_tick < 0:
				_remove_at(i)
			else:
				end_at(i, at_tick)
			return true
		i -= 1
	return false


## Drops shots older than `max_age_ticks` (max range reached).
func expire(now_tick: int, max_age_ticks: int) -> void:
	var i: int = shooter.size() - 1
	while i >= 0:
		if now_tick - spawn_tick[i] > max_age_ticks:
			_remove_at(i)
		i -= 1


func _remove_at(i: int) -> void:
	shooter.remove_at(i)
	weapon_slot.remove_at(i)
	seed_byte.remove_at(i)
	yaw_q.remove_at(i)
	pitch_q.remove_at(i)
	spawn_tick.remove_at(i)
	burst_tick.remove_at(i)
	end_tick.remove_at(i)
	flying.remove_at(i)
	origin.remove_at(i)
	velocity.remove_at(i)
	team.remove_at(i)
	tested.remove_at(i)
	sampled_to.remove_at(i)


func _prune_keys() -> void:
	if _seen.size() < 256:
		return
	for k: int in _seen.keys():
		if _newest - _seen[k] > KEY_KEEP_TICKS:
			var _e: bool = _seen.erase(k)
