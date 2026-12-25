class_name NetShots extends RefCounted
## NET-67 (04 s3.6, R0 C2-35): the client's PROJECTILE_BATCH shots behind NetSimView. ShotTracker keeps them (dedupe,
## HIT, flak fuse); `step` (from NetSimView.sample) launches each once the render tick reaches its spawn tick, from the
## shooter's interpolated pose: the shooter's muzzle (def radius along the decoded direction) with the shooter's velocity
## plus the projectile's speed, as the sim spawns it. A straight shot is then `origin + velocity * age`
## (Kinematics.step_projectile without gravity and transport). It ends at its projectile's lifetime, a HIT or its fuse.
## Nothing is allocated per shot per step or read. Shots have no EntityId (R0 A-112): presentation only.

const MAX_BURSTS: int = 64                  ## unread flak bursts kept (a view nobody draws)

var tracker: ShotTracker = ShotTracker.new()
var _bursts: PackedVector3Array = PackedVector3Array()
var _due: PackedInt32Array = PackedInt32Array()


## Advances every shot to `v.render_tick`.
func step(v: NetSimView) -> void:
	var r: float = v.render_tick
	if tracker.count() == 0 or r <= 0.0:
		return
	var dt: float = 1.0 / float(v.defs.tick_hz)
	for i: int in tracker.count():
		var born: int = tracker.spawn_tick[i]
		var slot: int = tracker.weapon_slot[i]
		var known: bool = slot < v.defs.shot_life.size()
		tracker.end_at(i, born + (v.defs.shot_life[slot] if known else 0))
		if r < float(born):
			continue
		if tracker.flying[i] == 0 and known:
			_launch(v, i, (r - float(born)) * dt)
		var burst: int = tracker.burst_tick[i]
		if burst >= 0 and tracker.flying[i] != 0:
			var at: int = mini(burst, tracker.end_tick[i])           # a HIT before the fuse: the early burst
			if r >= float(at) and _bursts.size() < MAX_BURSTS:
				var _a: bool = _bursts.append(tracker.origin[i] + tracker.velocity[i] * (float(at - born) * dt))
				tracker.end_at(i, at)
	tracker.take_due_bursts(floori(r), _due)
	_due.clear()
	tracker.retire(r)
	tracker.expire(floori(r), v.defs.shot_max_life)


## `age_s`: how long ago the shot left, so the shooter is taken back along its velocity to where it fired.
func _launch(v: NetSimView, i: int, age_s: float) -> void:
	var s: int = tracker.shooter[i]
	if s >= Roster.CAPACITY or not v.live(s) or not v.pose.has_ori(s):
		return                                                   # not replicated (yet): tried again until its end
	var q: Vector4 = v.pose.rot_of(s)
	var b: Basis = Basis(Quaternion(q.x, q.y, q.z, q.w))
	var dir: Vector3 = ProjectileBatch.dequantize_dir(Basis(b.x, b.y, -b.z), tracker.yaw_q[i], tracker.pitch_q[i])
	var own: Vector3 = v.pose.vel_of(s)
	var d: int = v.roster.def_of(s)
	var muzzle: float = v.defs.radius[d] if v.defs.valid(d) else 0.0
	var at: Vector3 = v.pose.pos_of(s) - own * age_s + dir * muzzle
	tracker.launch(i, at, own + dir * v.defs.shot_speed[tracker.weapon_slot[i]])


## The shots in flight at the render tick: positions, velocities and one NetSimView.SHOT_STRIDE info row each. The
## arrays are resized to the count (kept by the caller, so no growth once warm). Returns the count.
func read(v: NetSimView, out_pos: PackedVector3Array, out_vel: PackedVector3Array, out_info: PackedInt32Array) -> int:
	var total: int = tracker.count()
	var _a: int = out_pos.resize(total)
	var _b: int = out_vel.resize(total)
	var _c: int = out_info.resize(total * NetSimView.SHOT_STRIDE)
	var dt: float = 1.0 / float(v.defs.tick_hz)
	var n: int = 0
	for i: int in total:
		if tracker.flying[i] == 0:
			continue
		var age: float = maxf(v.render_tick - float(tracker.spawn_tick[i]), 0.0)   # the clock may step back: stays out
		out_pos[n] = tracker.origin[i] + tracker.velocity[i] * (age * dt)
		out_vel[n] = tracker.velocity[i]
		var row: int = n * NetSimView.SHOT_STRIDE
		out_info[row] = tracker.shooter[i]
		out_info[row + 1] = tracker.seed_byte[i]
		out_info[row + 2] = tracker.spawn_tick[i]
		out_info[row + NetSimView.SHOT_TEAM] = v.roster.team_of(tracker.shooter[i])
		n += 1
	var _d: int = out_pos.resize(n)
	var _e: int = out_vel.resize(n)
	var _f: int = out_info.resize(n * NetSimView.SHOT_STRIDE)
	return n


## Moves the flak burst positions since the last call into `out_pos`; returns the count.
func read_bursts(out_pos: PackedVector3Array) -> int:
	out_pos.clear()
	out_pos.append_array(_bursts)
	_bursts.clear()
	return out_pos.size()
