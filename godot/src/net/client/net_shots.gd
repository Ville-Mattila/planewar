class_name NetShots extends RefCounted
## NET-67 (04 s3.6, R0 C2-35): the client's PROJECTILE_BATCH shots behind NetSimView. ShotTracker keeps them (dedupe,
## HIT, flak fuse); `step` (from NetSimView.sample) launches each once the render tick reaches its spawn tick, from the
## shooter's replicated state at that tick (the frame the server quantised the direction against; the interpolated pose
## taken back along its velocity when the frame is not held): the muzzle (def radius along the decoded direction) with
## the shooter's velocity plus the projectile's speed, as the sim spawns it. A straight shot is then `origin + velocity * age`
## (Kinematics.step_projectile without gravity and transport). It ends at its projectile's lifetime, a HIT, its fuse or the ground.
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
	var due: bool = false
	var ended: bool = false
	for i: int in tracker.count():
		var born: int = tracker.spawn_tick[i]
		if tracker.flying[i] == 0:
			var slot: int = tracker.weapon_slot[i]
			var known: bool = slot < v.defs.shot_life.size()
			tracker.end_at(i, born + (v.defs.shot_life[slot] if known else 0))     # also for one never launched
			if known and r >= float(born):
				_launch(v, i, (r - float(born)) * dt)
		if tracker.flying[i] != 0:
			_ground(v, i, mini(floori(r), tracker.end_tick[i]), dt)
		var burst: int = tracker.burst_tick[i]
		if burst >= 0:
			due = due or r >= float(burst)
			if tracker.flying[i] != 0:
				_burst(i, mini(burst, tracker.end_tick[i]), r, dt)
		ended = ended or r >= float(tracker.end_tick[i])
	if due:
		tracker.take_due_bursts(floori(r), _due)
		_due.clear()
	if ended:                                                    # most ticks remove nothing: no second walk
		tracker.retire(r)
		tracker.expire(floori(r), v.defs.shot_max_life)


## Shots stopped by the ground (no HIT names them): as Collision._ground, each whole tick up to `to` once, at its
## end-of-tick position, against the terrain plus the projectile's radius; no sample above the relief band.
func _ground(v: NetSimView, i: int, to: int, dt: float) -> void:
	var born: int = tracker.spawn_tick[i]
	var pr: float = v.defs.radius[v.defs.shot_def[tracker.weapon_slot[i]]]   # launched, so the slot has a projectile
	var lim: float = Sphere.PLANET_RADIUS + Sphere.RELIEF_MAX + pr
	for t: int in range(tracker.tested[i] + 1, to + 1):
		var p: Vector3 = tracker.origin[i] + tracker.velocity[i] * (float(t - born) * dt)
		var at: float = p.length()
		if at <= lim and at - Sphere.PLANET_RADIUS < v.terrain_height(p) + pr:
			tracker.end_at(i, t)
			break
	tracker.tested[i] = maxi(tracker.tested[i], to)


## Records the burst of flying flak shell `i` once the render tick reaches `at` (its fuse, or an earlier HIT).
func _burst(i: int, at: int, r: float, dt: float) -> void:
	if r >= float(at) and _bursts.size() < MAX_BURSTS:
		var age: float = float(at - tracker.spawn_tick[i]) * dt
		var _a: bool = _bursts.append(tracker.origin[i] + tracker.velocity[i] * age)
		tracker.end_at(i, at)


## The shooter's frame of the spawn tick; else its sampled pose, the position taken back `age_s` (how long ago the shot
## left) along its velocity.
func _launch(v: NetSimView, i: int, age_s: float) -> void:
	var s: int = tracker.shooter[i]
	if s >= Roster.CAPACITY or not v.roster.has(s):
		return
	var p: Vector3
	var own: Vector3
	var q: Vector4
	if v.pose.evaluate_at(s, tracker.spawn_tick[i]):
		p = v.pose.at_pos
		own = v.pose.at_vel
		q = v.pose.at_rot
	elif v.live(s) and v.pose.has_ori(s):
		own = v.pose.vel_of(s)
		p = v.pose.pos_of(s) - own * age_s
		q = v.pose.rot_of(s)
	else:
		return                                                   # not replicated (yet): tried again until its end
	var b: Basis = Basis(Quaternion(q.x, q.y, q.z, q.w))
	var dir: Vector3 = ProjectileBatch.dequantize_dir(Basis(b.x, b.y, -b.z), tracker.yaw_q[i], tracker.pitch_q[i])
	var d: int = v.roster.def_of(s)
	var muzzle: float = v.defs.radius[d] if v.defs.valid(d) else 0.0
	tracker.launch(i, p + dir * muzzle, own + dir * v.defs.shot_speed[tracker.weapon_slot[i]], v.roster.team_of(s))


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
		out_info[row + NetSimView.SHOT_TEAM] = tracker.team[i]
		out_info[row + NetSimView.SHOT_PROJECTILE] = v.defs.shot_def[tracker.weapon_slot[i]]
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
