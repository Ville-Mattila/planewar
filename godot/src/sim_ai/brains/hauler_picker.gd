class_name HaulerPicker extends RefCounted
## The Hauler's choice points (05 s6.5; AI-15): which Extractor to ferry from, which Refinery to drop at, which wreck to
## tow, and where on the ground to put down beside a structure. Static; every call reads `SimView` and the caller's
## `HaulerParams` only (own team's structures, wrecks the team can see through the view, no hidden information) and
## runs on the choice period of the class (05 s10), never per tick. List getters allocate their one list.


## 05 s6.5 FERRY_PICK: among the team's finished Extractors whose buffer is at least `pick_buffer01` of the hold the one
## with the best `buffer / (1 + eta_s / eta_scale_s)` (eta = ground distance / `v_cruise`); with none that full, the
## fullest one above `min_buffer01`. 0 when no Extractor is worth a trip. The risk term of the 05 formula is neutral
## (the threat map is the Commander's; the Hauler flies at cruise and the RTB / safety rules cover it).
static func pick_extractor(id: int, view: SimView, hp: HaulerParams, v_cruise: float) -> int:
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
			var u: float = buf / (1.0 + eta / hp.eta_scale_s)
			if u > best_u:
				best_u = u
				best = sid
		elif buf > fullest_buf:
			fullest_buf = buf
			fullest = sid
	return best if best != 0 else fullest


## 05 s6.5 FERRY_DROP: the nearest finished Refinery of the team that is not inside the automatic pipe radius of
## `source` (a live Extractor; else no exclusion: ferrying to a piped Refinery is pointless, the pipe already does it).
static func pick_refinery(id: int, view: SimView, hp: HaulerParams, source: int) -> int:
	var p: Vector3 = view.pos(id)
	var best: int = 0
	var best_d: float = INF
	var src_ok: bool = source != 0 and view.alive(source) and hp.extractor[maxi(view.def_id(source), 0)] == 1
	for sid: int in view.structures():
		if not hp.friendly(hp.refinery, sid, id, view):
			continue
		if src_ok and Guidance.ground_dist(view.pos(source), view.pos(sid)) <= hp.pipe_m[view.def_id(sid)]:
			continue
		var d: float = Guidance.ground_dist(p, view.pos(sid))
		if d < best_d:
			best_d = d
			best = sid
	return best


## 05 s6.5 TOW_SCAN: the best free wreck within `tow_scan_m` of the Hauler (its route, sampled at the think) with no
## enemy ship the team sees within `tow_enemy_clear_m` of it: highest `wreck_ore / (1 + dist / tow_scan_m)`. 0 for none.
## The enemy ships are the caller's `TeamPicture` (visible ones only; vision, never the roster).
static func pick_wreck(id: int, view: SimView, hp: HaulerParams, picture: TeamPicture, tick: int) -> int:
	var p: Vector3 = view.pos(id)
	var team: int = view.team(id)
	var best: int = 0
	var best_u: float = -1.0
	for w: int in view.wrecks():
		if (view.flags(w) & EntityStore.F_TETHERED) != 0 or view.wreck_ore(w) <= 0.0 or not view.visible_to(team, w):
			continue
		var d: float = p.distance_to(view.pos(w))
		if d > hp.tow_scan:
			continue
		var u: float = view.wreck_ore(w) / (1.0 + d / hp.tow_scan)
		if u > best_u and picture.near(view, team, tick, view.pos(w), hp.tow_clear) == 0:
			best_u = u
			best = w
	return best


## The ground point beside structure `sid` on the side `from` is on, `radius + reach_frac x salvage_deliver_m` out: inside
## the sim's load / unload / delivery reach (`radius + salvage_deliver_m`, I4 / I5 / W8) for a ship down to the ground
## there, and outside the structure's own footprint (a ship does not land on a Refinery). `who` (the ship's slot) picks one of
## eight spots round the structure, starting on the side `from` is on, so Haulers at one structure do not land on each other.
static func beside(sid: int, from: Vector3, view: SimView, hp: HaulerParams, terrain: Terrain, who: int = 0) -> Vector3:
	var c: Vector3 = view.pos(sid)
	var up: Vector3 = c.normalized()
	var off: float = view.radius(sid) + hp.deliver_m * hp.reach_frac
	var a: float = off / c.length()
	var dir: Vector3 = Guidance.toward(c, from, up).rotated(up, TAU * float(who & 7) / 8.0)   # one of 8 spots: Haulers do not share one
	var n: Vector3 = up * cos(a) + dir * sin(a)
	return n * (Sphere.PLANET_RADIUS + terrain.height_at(n))
