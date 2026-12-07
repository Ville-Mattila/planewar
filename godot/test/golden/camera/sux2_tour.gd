class_name Sux2Tour extends RefCounted
## UX-02 (S-UX-2) scripted tour for Sux2Scene `--script=tour` (screenshot and the windowed perf note): a loop,
## an inverted pass, peek on/off, release, the Commander snap, a polar alert jump, a pole sweep, the snap back,
## home and possess, on the real Dart. Each event fires once when the scene clock passes its time.

const EVENTS: Array[float] = [11.0, 13.0, 14.0, 16.0, 17.5, 19.0, 19.5, 23.0, 24.5, 26.0]


static func drive(s: Sux2Scene, t: float) -> void:
	var f: Sux2Flight = s.flight
	if s.rig.tier == Sux2Rig.Tier.CHASE and not s.rig.peeking:
		f.input.thrust = 0.8
		f.input.yaw = 0.0
		f.input.pitch = 1.0 if (t > 1.0 and t < 4.15) else (_level_pitch(f) if t >= 4.15 else 0.0)
		f.input.roll = 0.0
		if t >= 6.0 and t < 9.5:
			_bank(f, 180.0)
		elif t >= 9.5 and t < 11.0:
			_bank(f, 0.0)
	s.set_meta(&"tour_pole", t >= 19.5 and t < 23.0)
	for i: int in EVENTS.size():
		if t >= EVENTS[i] and not s.has_meta(StringName("tour_%d" % i)):
			s.set_meta(StringName("tour_%d" % i), true)
			_event(s, i)


static func _event(s: Sux2Scene, i: int) -> void:
	match i:
		0: s.rig.peek(true)
		1: s.rig.peek(false)
		2: s.rig.release()
		3: s.rig.snap(6000.0)
		4: s.rig.jump(Sphere.from_lat_lon(deg_to_rad(75.0), Sphere.lat_lon(s.rig.orbit.d_f).y + PI, 1.0))
		5: s.rig.orbit.compass_tap(s.flight.p.normalized())
		6: s.rig.snap(2000.0)
		7: s.rig.snap(900.0)
		8: s.rig.home(s.flight.p.normalized())
		9: s.rig.possess()


## Roll toward `bank_deg` (+ = right wing down) with a P-controller, nose held level.
static func _bank(f: Sux2Flight, bank_deg: float) -> void:
	var n: Vector3 = f.p.normalized()
	var bank: float = CamMath.bank_angle(Basis(f.fwd.cross(f.up), f.up, -f.fwd), n)
	f.input.roll = clampf(wrapf(deg_to_rad(bank_deg) - bank, -PI, PI) / deg_to_rad(40.0), -1.0, 1.0)


## Pitch input that eases the nose to the horizon, upright or inverted (body up decides the sign).
static func _level_pitch(f: Sux2Flight) -> float:
	var n: Vector3 = f.p.normalized()
	var climb: float = asin(clampf(f.fwd.dot(n), -1.0, 1.0))
	return clampf(-climb / deg_to_rad(20.0) * signf(f.up.dot(n) + 1e-3), -1.0, 1.0)
