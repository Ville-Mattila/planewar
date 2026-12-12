class_name HaulerPicker extends RefCounted
## The Hauler's choice points (05 s6.5; AI-15): which Extractor to ferry from, which Refinery to drop at, which wreck to
## tow, and where on the ground to put down beside a structure. Static; every call reads `SimView` and the caller's
## `HaulerParams` only (own team's structures, wrecks the team can see through the view, no hidden information) and
## runs on the choice period of the class (05 s10), never per tick. List getters allocate their one list.


## 05 s6.5 FERRY_PICK: among the team's finished Extractors whose buffer is at least `pick_buffer01` of the hold the one
## with the best `buffer / (1 + eta_s / eta_scale_s)` (eta = ground distance / `v_cruise`); with none that full, the
## fullest one above `min_buffer01`. 0 when no Extractor is worth a trip. The risk term of the 05 formula is neutral
## (the threat map is the Commander's; the Hauler flies at cruise and the RTB / safety rules cover it).
static func pick_extractor(id: int, view: SimView, hp: HaulerParams, st: AiState, v_cruise: float) -> int:
	var p: Vector3 = view.pos(id)
	var best: int = 0
	var best_u: float = -1.0
	var fullest: int = 0
	var fullest_buf: float = 0.0
	for sid: int in view.structures():
		if not hp.friendly(hp.extractor, sid, id, view):
			continue
		var buf: float = view.cargo(sid)
		if buf < hp.min_buffer01 * hp.cargo_cap:
			continue
		if buf >= hp.pick_buffer01 * hp.cargo_cap:
			var eta: float = Guidance.ground_dist(p, view.pos(sid)) / v_cruise
			var u: float = buf / (1.0 + eta / hp.eta_scale_s) / float(1 + st.target_count[EntityId.slot(sid)])   # each Hauler already bound there halves the share
			if u > best_u:
				best_u = u
				best = sid
		elif buf > fullest_buf:
			fullest_buf = buf
			fullest = sid
	return best if best != 0 else fullest


## The friendly Extractor with a worthwhile buffer whose sim load reach (`radius + salvage_deliver_m`, 3D, I4) holds `id`; else 0.
static func extractor_at(id: int, view: SimView, hp: HaulerParams) -> int:
	var p: Vector3 = view.pos(id)
	for sid: int in view.structures():
		if hp.friendly(hp.extractor, sid, id, view) and view.cargo(sid) >= hp.min_buffer01 * hp.cargo_cap \
				and p.distance_to(view.pos(sid)) <= view.radius(sid) + hp.deliver_m:
			return sid
	return 0


## 05 s6.5 FERRY_DROP: the nearest finished Refinery of the team that is not inside the automatic pipe radius of
## `source` (a live Extractor; else no exclusion: ferrying to a piped Refinery is pointless, the pipe already does it); the
## ground distance is scaled by 1 + the Haulers already bound to it (the eight spots).
static func pick_refinery(id: int, view: SimView, hp: HaulerParams, st: AiState, source: int) -> int:
	var p: Vector3 = view.pos(id)
	var best: int = 0
	var best_d: float = INF
	var src_ok: bool = source != 0 and view.alive(source) and hp.extractor[maxi(view.def_id(source), 0)] == 1
	for sid: int in view.structures():
		if not hp.friendly(hp.refinery, sid, id, view):
			continue
		if src_ok and Guidance.ground_dist(view.pos(source), view.pos(sid)) <= hp.pipe_m[view.def_id(sid)]:
			continue
		var d: float = Guidance.ground_dist(p, view.pos(sid)) * float(1 + st.target_count[EntityId.slot(sid)])   # a crowded Refinery is farther
		if d < best_d:
			best_d = d
			best = sid
	return best


## 05 s6.5 TOW_SCAN: the best free wreck within `tow_scan_m` of the Hauler (its route, sampled at the think) with no
## enemy ship the team sees within `tow_enemy_clear_m` of it: highest `wreck_ore / (1 + dist / tow_scan_m)`. 0 for none.
## The enemy ships are the caller's `TeamPicture` (visible ones only; vision, never the roster).
static func pick_wreck(id: int, view: SimView, hp: HaulerParams, picture: TeamPicture, st: AiState, v_cruise: float, tick: int) -> int:
	var p: Vector3 = view.pos(id)
	var team: int = view.team(id)
	var best: int = 0
	var best_u: float = -1.0
	for w: int in view.wrecks():
		if (view.flags(w) & EntityStore.F_TETHERED) != 0 or view.wreck_ore(w) <= 0.0 or not view.visible_to(team, w):
			continue
		var d: float = p.distance_to(view.pos(w))
		if d > hp.tow_scan or st.target_count[EntityId.slot(w)] > (1 if st.target[EntityId.slot(id)] == w else 0):
			continue   # out of the scan, or another ship already has it as its target
		var u: float = view.wreck_ore(w) / (1.0 + d / hp.tow_scan)
		if u > best_u and picture.near(view, team, tick, view.pos(w), hp.tow_clear) == 0 and not wreck_expires(id, w, view, hp, v_cruise):
			best_u = u
			best = w
	return best


## R0 A-186.2 (W4 frees a wreck at `wreck_lifetime_s`, towed or not): true when the wreck's remaining life (`SimView.wreck_life_s`,
## known only when >= 0) is shorter than the approach at `v_cruise` + the tow to the nearest friendly Refinery at the loaded
## cruise + `life_margin_s`; also true with no Refinery to take it to.
static func wreck_expires(id: int, w: int, view: SimView, hp: HaulerParams, v_cruise: float) -> bool:
	var life: float = view.wreck_life_s(w)
	if life < 0.0:
		return false
	var wp: Vector3 = view.pos(w)
	var best: float = INF
	for sid: int in view.structures():
		if hp.friendly(hp.refinery, sid, id, view):
			best = minf(best, Guidance.ground_dist(wp, view.pos(sid)))
	return best == INF or life < view.pos(id).distance_to(wp) / v_cruise + best / hp.v_loaded + hp.life_margin_s


## The ground point beside structure `sid`, `radius + reach_frac x salvage_deliver_m` out: inside the sim's load / unload /
## delivery reach (`radius + salvage_deliver_m`, I4 / I5 / W8) for a ship down to the ground there, and outside the
## structure's own footprint (a ship does not land on a Refinery). `spot` (0..7) is one of eight FIXED bearings round the
## structure (`base` rotated by 45 degrees x spot), so two Haulers on different spots are at least a chord apart whatever
## side they come from; HaulerJobs hands the spots out (a claim per ship).
static func beside(sid: int, view: SimView, hp: HaulerParams, terrain: Terrain, spot: int = 0) -> Vector3:
	var c: Vector3 = view.pos(sid)
	var up: Vector3 = c.normalized()
	var a: float = (view.radius(sid) + hp.deliver_m * hp.reach_frac) / c.length()
	var n: Vector3 = up * cos(a) + _base(up).rotated(up, TAU * float(spot & 7) / 8.0) * sin(a)
	return n * (Sphere.PLANET_RADIUS + terrain.height_at(n))


## The fixed bearing of spot 0 at `up`: the world x axis projected onto the tangent plane (z when x is the up axis).
static func _base(up: Vector3) -> Vector3:
	var r: Vector3 = Vector3.RIGHT - up * up.x
	return (r if r.length_squared() > 0.01 else Vector3.BACK - up * up.z).normalized()


## The spot of `sid` on the side `from` is on (the nearest of the eight bearings).
static func spot_toward(sid: int, from: Vector3, view: SimView) -> int:
	var c: Vector3 = view.pos(sid)
	var up: Vector3 = c.normalized()
	var b: Vector3 = _base(up)
	var d: Vector3 = Guidance.toward(c, from, up)
	return posmod(roundi(atan2(up.dot(b.cross(d)), b.dot(d)) / TAU * 8.0), 8)
