extends GdUnitTestSuite
## SC-41 addendum (AI-55; AI-53 ruling Q2, 05 s7.3: the resolved build site is canonical, OB6 / BP1). On the SC-41 world
## (cradle, slots 0 and 2, seed 41, vanguard_standard on slot 0) a finished friendly Outpost stamped 795 m to the side of
## the home-trap anchor puts candidate 0 inside the 800 m friendly spacing, so `resolve_site` answers a candidate k > 0.
## The book's `order move` flies the escort to that candidate, the sim accepts the Outpost there, and no build meets
## NO_PRESENCE (sim) or WAIT_PRESENCE (host: `when: presence` and the build read one site). `CommanderHost.presence` itself,
## with the blocker 720 m aside so the candidate lands in an outer ring: a Dart in reach of the candidate but not of the
## anchor is present, the mirror Dart is not. With every candidate blocked, the move and the presence fall back to the
## anchor and the build waits for its site.

const HZ: int = Ai23Kit.HZ
const R: float = Sphere.PLANET_RADIUS
const TOTAL_S: int = 330
const SIDE_M: float = 795.0   # < outpost_spacing_friendly_m + one cell (the planner's margin), > it less one ring
const SIDE_OUTER_M: float = 720.0   # every candidate of rings 0-2 (<= 80 m) inside the spacing; an outer-ring one clear
const DART_M: float = 200.0         # the Dart's ground distance past the candidate (or back past the anchor)
const DART_AGL_M: float = 60.0


func _book() -> OpeningBook:
	for b: OpeningBook in Ai23Kit.shipped_books():
		if b.id == &"vanguard_standard":
			return b
	return null


func _outpost_step(book: OpeningBook) -> int:
	for i: int in book.n_steps:
		if book.kind_of(i) == OpeningBook.Do.BUILD and book.def_of(i) == Ai23Kit.def(&"outpost"):
			return i
	return -1


# A planner loaded with team 0's structures as the store has them (what the bot's own list holds).
func _planner(w: SimWorld) -> BuildPlanner:
	var p: BuildPlanner = Ai23Kit.planner()
	var st: EntityStore = w.store()
	for s: int in st.structures:
		if st.team[s] == 0:
			p.add_own(st.def_id[s], st.pos[s].normalized(), (st.flags[s] & EntityStore.F_BUILDING) == 0)
	return p


# `a` moved `metres` along the ground, at a right angle to the great circle from `from`.
func _aside(from: Vector3, a: Vector3, metres: float) -> Vector3:
	var t: Vector3 = from.cross(a).normalized()
	var ang: float = metres / R
	return (a * cos(ang) + t * sin(ang)).normalized()


func _stamp_outpost(w: SimWorld, dir: Vector3) -> int:
	return w.economy().build.stamp(0, Ai23Kit.def(&"outpost"), Sphere.cell_of(dir, Sphere.GRID_BUILD), 0, true)


func test_ring_0_blocked_the_escort_flies_to_the_resolved_site_and_the_outpost_is_accepted() -> void:
	var book: OpeningBook = _book()
	assert_object(book).is_not_null()
	var step: int = _outpost_step(book)
	var tok: SiteToken = book.token_of(step)
	var outpost: int = Ai23Kit.def(&"outpost")
	var w: SimWorld = Ai23Kit.world(41, &"cradle", true, book.doctrine, book.doctrine)
	var pre: BuildPlanner = _planner(w)
	var anchor: Vector3 = pre.anchor(tok, 0, 0)
	var core: Vector3 = Ai23Kit.sites().slot_dir(0)
	var blocker: int = _stamp_outpost(w, _aside(core, anchor, SIDE_M))
	assert_int(blocker).is_greater(0)
	pre = _planner(w)
	assert_bool(pre.accepts(outpost, anchor)).override_failure_message("candidate 0 must be blocked").is_false()
	var want: Vector3 = pre.resolve_site(outpost, tok, 0, 0, 0)
	assert_bool(want != Vector3.ZERO).override_failure_message("no candidate resolves").is_true()
	assert_int(pre.last_k).is_greater(0)
	var cb: CommanderBrain = Ai23Kit.commander(&"cradle", [book])
	var _d: AiDriver = Ai23Kit.driver(w, cb, [0])
	var view: SimView = w.view()
	var st: EntityStore = w.store()
	var dart: int = Ai23Kit.def(&"dart")
	var move_point: Vector3 = Vector3.ZERO
	var last_thinks: int = 0
	for tick: int in TOTAL_S * HZ:
		w.step()
		var _e: Array[SimEvent] = w.drain_events()
		var run: BookRun = cb.run_of(0)
		if run == null or cb.st_thinks == last_thinks:
			continue
		last_thinks = cb.st_thinks
		if run.cursor > step:
			break
		if run.cursor == step and move_point == Vector3.ZERO:
			for s: int in st.ships:
				var h: OrderSpec = view.order_head(st.id_of(s))
				if st.def_id[s] == dart and st.owner[s] == 0 and h != null and h.kind == OrderSpec.Kind.MOVE and h.issuer == 0:
					move_point = h.point
	var _f: Array[SimEvent] = Ai23Kit.run(w, HZ)   # the accepted build is in the intake until the next tick
	var run_end: BookRun = cb.run_of(0)
	assert_object(run_end).is_not_null()
	assert_int(run_end.outcome[step]).override_failure_message("outpost step outcome %d" % run_end.outcome[step]).is_equal(BookRun.DONE)
	assert_bool(move_point != Vector3.ZERO).override_failure_message("no book move seen").is_true()
	assert_float(move_point.normalized().angle_to(want) * R).override_failure_message(
			"move point %.1f m from the resolved site" % (move_point.normalized().angle_to(want) * R)).is_less(1.0)
	assert_int(cb.host.st_by_reject[Build.Reject.NO_PRESENCE]).is_equal(0)
	assert_int(cb.host.st_waits[CommanderHost.WAIT_PRESENCE]).is_equal(0)
	var placed: Vector3 = Vector3.ZERO
	for s: int in st.structures:
		if st.def_id[s] == outpost and st.owner[s] == 0 and st.id_of(s) != blocker:
			placed = st.pos[s].normalized()
	assert_bool(placed != Vector3.ZERO).override_failure_message("no new Outpost").is_true()
	var cell_m: float = BookParams.cell_m()
	assert_float(placed.angle_to(want) * R).is_less_equal(cell_m)              # at the resolved candidate (its snapped cell)
	assert_float(placed.angle_to(anchor) * R).is_greater(cell_m)               # not at the blocked anchor


func test_with_every_candidate_blocked_the_move_and_presence_fall_back_to_the_anchor() -> void:
	var rig: Array = _idle_rig(55, 0.0)   # the Outpost on the anchor: every candidate lies within 800 m of it
	var w: SimWorld = rig[0]
	var cb: CommanderBrain = rig[1]
	var dart: int = rig[2]
	var anchor: Vector3 = rig[3]
	var tok: SiteToken = SiteToken.parse("outpost_site:home_trap")
	var outpost: int = Ai23Kit.def(&"outpost")
	var host: CommanderHost = cb.host
	assert_object(host).is_not_null()
	assert_bool(host.planner.resolve_site(outpost, tok, 0, 0, 0) == Vector3.ZERO).is_true()
	assert_int(host.planner.status).is_equal(BuildPlanner.Status.BLOCKED)
	host.site_def = outpost
	host.site_k = 0
	host.site_issued = 0
	assert_bool(host.presence(tok, outpost)).override_failure_message("presence is read at the anchor").is_true()
	host.cmds_left = 1
	assert_int(host.order(OrderSpec.Kind.MOVE, PackedInt32Array([Ai23Kit.def(&"dart")]), tok)).is_equal(OpeningBook.Out.DONE)
	var _s: Array[SimEvent] = Ai23Kit.run(w, 1)
	var h: OrderSpec = w.view().order_head(dart)
	assert_object(h).is_not_null()
	assert_float(h.point.normalized().angle_to(anchor) * R).is_less(1.0)
	host.cmds_left = 1
	assert_int(host.build(outpost, tok, 0, 0)).is_equal(OpeningBook.Out.WAIT)   # no site: WAIT_SITE, never a command


# A world with slot 0 only, a bot on an idle book (its move waits on t>=9999), a finished Outpost stamped `side_m` to the side
# of the home-trap anchor and one Dart of slot 0; the host is bound to slot 0 after 4 s. Returns [w, cb, dart, anchor].
func _idle_rig(seed_value: int, side_m: float) -> Array:
	var errs: Array[String] = []
	var book: OpeningBook = OpeningBook.compile({"id": "idle", "doctrine": "vanguard", "steps": [
		{"do": "order", "kind": "move", "unit": "dart", "to": "outpost_site:home_trap", "when": "t>=9999"},
		{"do": "build", "def": "outpost", "near": "outpost_site:home_trap", "when": "presence"}]}, Ai23Kit.content(), errs)
	assert_object(book).override_failure_message(str(errs)).is_not_null()
	var w: SimWorld = Ai23Kit.world(seed_value, &"cradle", false)
	var anchor: Vector3 = _planner(w).anchor(book.token_of(1), 0, 0)
	var core: Vector3 = Ai23Kit.sites().slot_dir(0)
	assert_int(_stamp_outpost(w, anchor if side_m == 0.0 else _aside(core, anchor, side_m))).is_greater(0)
	var cb: CommanderBrain = Ai23Kit.commander(&"cradle", [book])
	var d: AiDriver = Ai14Kit.driver(w, true, 3)
	d.set_brain(15, cb, true)
	d.schedule_bot(0, 1)
	var dart: int = IntelKit.spawn(w, &"dart", 0, 0, Ai23Kit.ground(w, anchor) + anchor * 120.0)
	var _e: Array[SimEvent] = Ai23Kit.run(w, 4 * HZ)
	return [w, cb, dart, anchor]


# The Dart DART_AGL_M above the ground under `dir`; its 3-D distances to the ground points of `near` and `far`.
func _put(w: SimWorld, dart: int, dir: Vector3, near: Vector3, far: Vector3, reach: float) -> void:
	var p: Vector3 = Ai23Kit.ground(w, dir) + dir * DART_AGL_M
	IntelKit.teleport(w, dart, p)
	var dn: float = p.distance_to(Ai23Kit.ground(w, near))
	var df: float = p.distance_to(Ai23Kit.ground(w, far))
	print("AI-55 presence rig: Dart %.1f m from the point in reach, %.1f m from the other (reach %.1f m)" % [dn, df, reach])
	assert_float(dn).override_failure_message("%.1f m from the point it must be in reach of (reach %.1f)" % [dn, reach]).is_less(reach)
	assert_float(df).override_failure_message("%.1f m from the point it must be out of reach of (reach %.1f)" % [df, reach]).is_greater(reach)


func test_commander_host_presence_measures_from_the_resolved_candidate_not_the_anchor() -> void:
	var rig: Array = _idle_rig(56, SIDE_OUTER_M)
	var w: SimWorld = rig[0]
	var cb: CommanderBrain = rig[1]
	var dart: int = rig[2]
	var anchor: Vector3 = rig[3]
	var host: CommanderHost = cb.host
	var outpost: int = Ai23Kit.def(&"outpost")
	var tok: SiteToken = SiteToken.parse("outpost_site:home_trap")
	var want: Vector3 = host.planner.resolve_site(outpost, tok, 0, 0, 0)
	assert_bool(want != Vector3.ZERO).override_failure_message("no candidate resolves").is_true()
	var gap: float = anchor.angle_to(want) * R
	assert_int(host.planner.last_k).override_failure_message("candidate %d" % host.planner.last_k).is_greater(2 * BuildPlanner.RING)
	assert_float(gap).override_failure_message("candidate %.1f m from the anchor" % gap).is_greater(100.0)
	print("AI-55 presence rig: candidate %d, %.1f m from the anchor" % [host.planner.last_k, gap])
	var reach: float = Ai23Kit.params().reach_m(Ai23Kit.content().economy.outpost_presence_radius_m)
	var axis: Vector3 = anchor.cross(want).normalized()
	host.site_def = outpost   # what OpeningBook sets before a `when: presence` check of this build (k 0, none issued)
	host.site_k = 0
	host.site_issued = 0
	# past the candidate, away from the anchor: in reach of the resolved site only
	_put(w, dart, anchor.rotated(axis, (gap + DART_M) / R).normalized(), want, anchor, reach)
	assert_bool(host.presence(tok, outpost)).override_failure_message("a Dart in reach of the resolved site is not present").is_true()
	# the mirror: back past the anchor, away from the candidate: in reach of the anchor only
	_put(w, dart, anchor.rotated(axis, -DART_M / R).normalized(), anchor, want, reach)
	assert_bool(host.presence(tok, outpost)).override_failure_message("a Dart in reach of the anchor only is present").is_false()
