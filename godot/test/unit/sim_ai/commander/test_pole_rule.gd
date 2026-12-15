extends GdUnitTestSuite
## AI-26 contract (05 s7.5 Expansion: "second Outpost toward a pole when the team holds >= 50 % of its half's fields"): the
## `pole` site token, `MapSites.pole`, `EconomyCount.held01`, `ExpansionJob`'s SRC_POLE (after the other triggers, once per
## slot, the pole token) and the gate of `EconomyManager` (first Outpost standing, `pole_after_s`, `pole_hold_frac`).

const HZ: int = 30
const SLOT: int = 0


class WaitHost extends CommanderHost:
	var answer: int = OpeningBook.Out.WAIT
	var seen_fuel: float = -1.0

	func order(_kind: int, _classes: PackedInt32Array, _tok: SiteToken) -> int:
		seen_fuel = pick_fuel01
		return answer


var _m: MapSites
var _p: BuildPlanner
var _c: ContentSet


func before_test() -> void:
	_c = Ai16Kit.content()
	_m = Ai23Kit.sites()
	_p = Ai23Kit.planner()
	_p.clear_view()


func _perc() -> Perception:
	return Perception.new(0, SLOT, IntelKit.profile("brutal"), IntelKit.tables())


func _def(id: StringName) -> int:
	return int(_c.entity_index[id])


func _economy() -> EconomyManager:
	var ep: EconomyParams = EconomyParams.from_dict(_c.bot_blocks["economy"], _c, HZ)
	return EconomyManager.new(ep, _c, _m, _p, Ai23Kit.params(), HZ)


func test_the_pole_token_parses_and_resolves_to_the_relay_station() -> void:
	var t: SiteToken = SiteToken.parse("pole")
	assert_object(t).is_not_null()
	assert_int(t.kind).is_equal(SiteToken.Kind.POLE)
	assert_int(SiteToken.Kind.POLE).is_equal(9)                                  # appended after OUTPOST
	_p.add_own(_def(&"core"), _m.slot_dir(SLOT), true)
	var a: Vector3 = _p.anchor(t, SLOT, 0)
	assert_vector(a).is_equal_approx(Vector3(0.0, 0.0, 1.0), Vector3(1e-4, 1e-4, 1e-4))
	assert_int(_p.status).is_equal(BuildPlanner.Status.OK)


func test_the_map_has_a_pole_from_its_relay_station() -> void:
	var pole: Vector3 = _m.pole(_m.slot_dir(SLOT))
	assert_float(pole.z).is_equal_approx(1.0, 1e-4)
	assert_vector(_m.pole(Vector3.ZERO)).is_not_equal(Vector3.ZERO)             # nearest to anywhere
	var bare: MapSites = MapSites.from_features({"start_slots": [{"slot": 0, "dir": [1.0, 0.0, 0.0]}], "nodes": []})
	assert_vector(bare.pole(Vector3.RIGHT)).is_equal(Vector3.ZERO)               # no relay station: no pole


func test_held_share_counts_finished_refineries_and_outposts_at_fields() -> void:
	var c: EconomyCount = EconomyCount.new(_c)
	c.set_served_m(700.0)
	c.set_hold_m(1000.0)
	var core: Vector3 = _m.slot_dir(SLOT)
	_p.add_own(_def(&"core"), core, true)
	c.load(SLOT, FakeSimView.new(), _perc(), _p, _m, Vector3.ZERO, 0.5)
	var contested: Vector3 = _m.contested(core)
	assert_float(c.held01(SLOT, contested)).is_equal(0.0)                        # nothing at a field
	_p.add_own(_def(&"refinery"), _m.home_field(SLOT, 1), true)
	assert_float(c.held01(SLOT, contested)).is_equal_approx(1.0 / 3.0, 1e-6)    # 2 home fields + the contested one
	_p.add_own(_def(&"outpost"), contested, false)                               # an unfinished site holds nothing
	assert_float(c.held01(SLOT, contested)).is_equal_approx(1.0 / 3.0, 1e-6)
	_p.add_own(_def(&"outpost"), contested, true)
	assert_float(c.held01(SLOT, contested)).is_equal_approx(2.0 / 3.0, 1e-6)


func test_the_pole_job_is_the_last_trigger_and_fires_once() -> void:
	var ep: EconomyParams = EconomyParams.from_dict(_c.bot_blocks["economy"], _c, HZ)
	var j: ExpansionJob = ExpansionJob.new(ep, Ai23Kit.params(), _def(&"outpost"), HZ)
	var errs: Array[String] = []
	var b: OpeningBook = OpeningBook.compile({"id": "t_book", "doctrine": "vanguard", "steps": [
		{"do": "produce", "def": "dart", "n": 1}]}, Ai23Kit.content(), errs)
	var run: BookRun = BookRun.new(b)
	run.done = true
	var ctx: BookContext = BookContext.new()
	assert_int(ExpansionJob.SRC_POLE).is_equal(8)
	assert_int(j.wanted(SLOT, run, ctx, false, false)).is_equal(0)
	assert_int(j.wanted(SLOT, run, ctx, true, true)).is_equal(ExpansionJob.SRC_DEPLETED)   # the other triggers first
	assert_int(j.wanted(SLOT, run, ctx, false, true)).is_equal(ExpansionJob.SRC_POLE)
	j.start(SLOT, ExpansionJob.SRC_POLE, 100)
	assert_int(j.wanted(SLOT, run, ctx, false, true)).is_equal(0)                # a job runs
	j.reset()
	j.start(SLOT, ExpansionJob.SRC_POLE, 100)
	j._phase[SLOT] = ExpansionJob.Phase.IDLE
	assert_int(j.wanted(SLOT, run, ctx, false, true)).is_equal(0)                # used up
	assert_int(j.used(SLOT) & ExpansionJob.SRC_POLE).is_equal(ExpansionJob.SRC_POLE)
	assert_int(j.st_pole[SLOT]).is_equal(0)


func test_the_gate_needs_the_first_outpost_the_time_and_the_held_fields() -> void:
	var e: EconomyManager = _economy()
	var core: Vector3 = _m.slot_dir(SLOT)
	_p.add_own(_def(&"core"), core, true)
	_p.add_own(_def(&"refinery"), _m.home_field(SLOT, 1), true)
	var cnt: EconomyCount = e.counts()
	cnt.load(SLOT, FakeSimView.new(), _perc(), _p, _m, Vector3.ZERO, 0.5)
	cnt.core = core
	var after: int = e.prm.pole_after_ticks
	assert_int(after).is_equal(540 * HZ)
	cnt.done[_def(&"outpost")] = 1
	assert_bool(cnt.pole_due(SLOT, after - 1, e.prm)).is_false()                         # not yet
	assert_bool(cnt.pole_due(SLOT, after, e.prm)).is_false()                             # 1 of 3 fields held: below 0.5
	_p.add_own(_def(&"outpost"), _m.contested(core), true)
	assert_bool(cnt.pole_due(SLOT, after, e.prm)).is_true()                              # 2 of 3
	cnt.done[_def(&"outpost")] = 0
	assert_bool(cnt.pole_due(SLOT, after, e.prm)).is_false()                             # no first Outpost yet


# The pole trip needs a fuelled unit (`pole_fuel01`, the RTB rule turns a thin tank back) and waits for one without running
# out its timeout; any other trigger asks for no fuel and times out as before.
func test_the_pole_trip_asks_for_fuel_and_waits_for_a_unit() -> void:
	var ep: EconomyParams = EconomyParams.from_dict(_c.bot_blocks["economy"], _c, HZ)
	assert_float(ep.pole_fuel01).is_equal_approx(0.9, 1e-6)
	var half: int = roundi(float(ep.expand_ticks) * 0.5)
	var h: WaitHost = WaitHost.new(_c, Ai23Kit.params(), _p, HZ)
	var j: ExpansionJob = ExpansionJob.new(ep, Ai23Kit.params(), _def(&"outpost"), HZ)
	j.start(SLOT, ExpansionJob.SRC_POLE, 0)
	var t: int = 0
	for _i: int in 10:
		t += half
		assert_int(j.step(SLOT, t, null, h)).is_equal(EconomyManager.NONE)
		assert_int(j.phase_of(SLOT)).is_equal(ExpansionJob.Phase.MOVE)           # still waiting: not dropped
	assert_float(h.seen_fuel).is_equal_approx(0.9, 1e-6)
	j.reset()
	j.start(SLOT, ExpansionJob.SRC_TRAP, 0)
	assert_int(j.step(SLOT, half, null, h)).is_equal(EconomyManager.NONE)
	assert_float(h.seen_fuel).is_equal(0.0)                                      # no fuel asked of the others
	assert_int(j.step(SLOT, ep.expand_ticks + 1, null, h)).is_equal(EconomyManager.NONE)
	assert_int(j.phase_of(SLOT)).is_equal(ExpansionJob.Phase.IDLE)               # timed out
