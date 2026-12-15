extends GdUnitTestSuite
## SC-44 commander_defends_raid (05 s11.2; AI-25): a Hard bot (shipped driver, `AiSession.make`) on cradle slot 0 plays
## vanguard_standard; slot 2 is an idle enemy with its start kit (no bot scheduled). At 6:00 three enemy Darts are spawned
## 1.5 km out on the line to the enemy base, flying in, and ordered to ATTACK the bot's Refinery. Pass: the bot builds or
## orders defence within 10 s (a TowerPlacer tower accepted, or a military GUARD accepted), and loses <= 2 structures
## over the next 3 minutes. timing: runaway guards only (R0 B.17 A-97)

const HZ: int = 30
const SLOTS: PackedInt32Array = [0, 2]
const ATTACK_AT_S: int = 360
const REACT_S: int = 10
const WATCH_S: int = 180
const OUT_M: float = 1500.0
const AGL_M: float = 300.0
const SPEED: float = 80.0


func test_sc44_bot_defends_a_raid_of_three_darts() -> void:
	var w: SimWorld = Ai27Kit.world(44, SLOTS, [&"vanguard", &"vanguard"], &"skirmish", PackedInt32Array(), true)
	var d: AiDriver = Ai27Kit.driver(w, PackedInt32Array([0]), 2, 2)
	var cb: CommanderBrain = Ai27Kit.commander(d)
	var only: Array[OpeningBook] = []
	for b: OpeningBook in Ai23Kit.shipped_books():
		if b.id == &"vanguard_standard":
			only.append(b)
	cb.set_books(only)
	# AI-26: the roster Darts would answer the raid themselves (own defence lowers the pressure ratio); this scenario is the
	# undefended base of AI-25, so the Hard roster is emptied here. The assertions are unchanged.
	Ai26Kit.set_roster(cb.economy.production, 2, {})
	var _h: int = Ai27Kit.run(w, ATTACK_AT_S * HZ)
	var before: PackedInt32Array = _structures(w, 0)
	var towers0: int = cb.economy.towers.st_placed[0]
	var guards0: int = cb.military.st_guards[0]
	_raid(w)
	var react: int = -1
	for s: int in WATCH_S:
		var _h2: int = Ai27Kit.run(w, HZ)
		if react < 0 and (cb.economy.towers.st_placed[0] > towers0 or cb.military.st_guards[0] > guards0):
			react = s + 1
	var lost: int = 0
	for id: int in before:
		lost += 0 if w.view().alive(id) else 1
	prints("SC-44: defence after", react, "s; lost", lost, "of", before.size(), "; towers", cb.economy.towers.st_placed[0] - towers0, "guards", cb.military.st_guards[0] - guards0)
	assert_int(react).override_failure_message("no defence ordered or built").is_greater(0)
	assert_int(react).override_failure_message("defence after %d s" % react).is_less_equal(REACT_S)
	assert_int(lost).override_failure_message("lost %d structures" % lost).is_less_equal(2)


# The ids of `slot`'s structures (sites included).
func _structures(w: SimWorld, slot: int) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for s: int in w.store().structures:
		if w.store().owner[s] == slot:
			var _a: bool = out.push_back(w.store().id_of(s))
	return out


# Three slot-2 Darts 1.5 km from slot 0's Core toward slot 2, 300 m AGL, flying in; ATTACK on slot 0's Refinery.
func _raid(w: SimWorld) -> void:
	var c: ContentSet = Ai27Kit.content()
	var sites: MapSites = Ai23Kit.sites()
	var home: Vector3 = sites.slot_dir(0)
	var foe: Vector3 = sites.slot_dir(2)
	var start: Vector3 = Sphere.slerp_dir(home, foe, OUT_M / (home.angle_to(foe) * Sphere.PLANET_RADIUS))
	var side: Vector3 = start.cross(foe).normalized()
	var dart: int = int(c.entity_index[&"dart"])
	var team: int = w.view().player_state(2).team
	for k: int in 3:
		var dir: Vector3 = (start + side * (float(k - 1) * 60.0 / Sphere.PLANET_RADIUS)).normalized()
		var p: Vector3 = dir * (Sphere.PLANET_RADIUS + w.terrain().height_at(dir) + AGL_M)
		var fwd: Vector3 = (home - dir * dir.dot(home)).normalized()
		var cmd: Command = CommandPayload.debug_spawn(2, dart, 2, team, p, fwd * SPEED, fwd)
		assert_int(w.apply_command(cmd).code).is_equal(CommandResult.Code.ACCEPTED)
	var _h: int = Ai27Kit.run(w, 1)
	var ids: PackedInt32Array = PackedInt32Array()
	var target: int = 0
	var st: EntityStore = w.store()
	for s: int in st.ships:
		if st.owner[s] == 2 and st.def_id[s] == dart:
			var _a: bool = ids.push_back(st.id_of(s))
	for s: int in st.structures:
		if st.owner[s] == 0 and st.def_id[s] == int(c.entity_index[&"refinery"]) and target == 0:
			target = st.id_of(s)
	assert_int(ids.size()).is_greater_equal(3)
	var spec: OrderSpec = OrderSpec.make(OrderSpec.Kind.ATTACK, target)
	assert_int(w.apply_command(Command.order(2, ids, spec)).code).is_equal(CommandResult.Code.ACCEPTED)
