extends GdUnitTestSuite
## R0 B.45 A-221 (C5, C7): a `pilot` DESTROY also credits a kill by the player's team on a victim that a unit possessed by
## the player hit within `scoring.json` `assist.window_s`. Scripted view and hand-built events.

const DONE: int = ObjectiveState.Status.DONE
const PENDING: int = ObjectiveState.Status.PENDING
const MINE: int = 1            ## the Dart the player flies
const WING: int = 2            ## a team Dart on autopilot
const TOWER: int = 3           ## the player's own tower
const FOE: int = 9             ## an enemy Dart, the killer in the negative case
const VICTIM: int = 20
const VICTIM_2: int = 21


## Objective: two enemy Darts, `pilot` unless `tag` is "". `poss` is what the player flies from the start (0 nothing).
func _make(tag: String = "pilot", assists: PackedStringArray = PackedStringArray(), poss: int = MINE) -> MissionHarness:
	var o: Dictionary = {"kind": "DESTROY", "params": {"def": "dart", "count": 2}}
	if tag != "":
		o["assist"] = tag
	var h: MissionHarness = MissionHarness.make([o])
	h.runtime.set_assists(assists)
	for id: int in [MINE, WING]:
		h.view.add(id, MissionHarness.DART, 0, 0)
	h.view.add(TOWER, MissionHarness.CORE, 0, 0)
	for id: int in [FOE, VICTIM, VICTIM_2]:
		h.view.add(id, MissionHarness.DART, 1, 1)
	_fly(h, poss)
	return h


func _fly(h: MissionHarness, id: int) -> void:
	for unit: int in [MINE, TOWER]:
		h.view.set_field(unit, "poss", 0 if unit == id else -1)
	h.step()                                   # the snapshot of the tick before sees it


func _hit(h: MissionHarness, by: int, on: int = VICTIM, damage: float = 8.0) -> void:
	h.step(MissionHarness.ev(SimEvent.Kind.HIT, on, by, 1, Vector3.ZERO, damage))


func _die(h: MissionHarness, by: int, on: int = VICTIM) -> void:
	h.view.kill(on)
	h.step(MissionHarness.ev(SimEvent.Kind.DEATH, on, by, 1))


func _window(h: MissionHarness, seconds: float = 10.0) -> int:
	return roundi(seconds / h.runtime._ctx.dt_s)


func test_a_team_kill_inside_the_window_after_the_players_hit_counts() -> void:
	var h: MissionHarness = _make()
	_hit(h, MINE)
	h.step([], _window(h) - 1)
	_die(h, WING)
	assert_int(h.state().count).is_equal(1)


func test_a_team_kill_one_tick_past_the_window_does_not_count() -> void:
	var h: MissionHarness = _make()
	_hit(h, MINE)
	h.step([], _window(h))
	_die(h, WING)
	assert_int(h.state().count).is_equal(0)


func test_a_hit_made_before_the_player_took_the_unit_does_not_count() -> void:
	var h: MissionHarness = _make("pilot", PackedStringArray(), 0)
	_hit(h, MINE)
	_fly(h, MINE)
	_die(h, WING)
	assert_int(h.state().count).is_equal(0)


func test_the_mark_stays_on_the_victim_after_the_player_moves_into_a_tower() -> void:
	var h: MissionHarness = _make()
	_hit(h, MINE)
	_fly(h, TOWER)
	_die(h, WING)
	assert_int(h.state().count).is_equal(1)


func test_a_killer_of_another_team_or_no_killer_gives_no_credit() -> void:
	var h: MissionHarness = _make()
	_hit(h, MINE)
	_hit(h, MINE, VICTIM_2)
	_die(h, FOE)
	_die(h, 0, VICTIM_2)
	assert_int(h.state().count).is_equal(0)


func test_the_players_own_kill_of_a_marked_victim_counts_once() -> void:
	var h: MissionHarness = _make()
	_hit(h, MINE)
	_die(h, MINE)
	assert_int(h.state().count).is_equal(1)
	assert_int(h.state().status).is_equal(PENDING)


func test_with_pilot_assist_every_team_kill_counts_and_no_mark_is_kept() -> void:
	var h: MissionHarness = _make("pilot", PackedStringArray(["pilot"]))
	_die(h, WING)
	_hit(h, MINE, VICTIM_2)
	assert_dict(h.runtime._ctx.marks).is_empty()
	_die(h, WING, VICTIM_2)
	assert_int(h.state().status).is_equal(DONE)


func test_an_untagged_destroy_counts_team_kills_as_before() -> void:
	var h: MissionHarness = _make("")
	_hit(h, MINE)
	assert_dict(h.runtime._ctx.marks).is_empty()
	_die(h, WING)
	_die(h, WING, VICTIM_2)
	assert_int(h.state().status).is_equal(DONE)


func test_another_window_is_followed() -> void:
	var h: MissionHarness = _make()
	h.runtime.set_assist_window_s(2.0)
	_hit(h, MINE)
	h.step([], _window(h, 2.0))
	_die(h, WING)
	assert_int(h.state().count).is_equal(0)
	_hit(h, MINE, VICTIM_2)
	h.step([], _window(h, 2.0) - 1)
	_die(h, WING, VICTIM_2)
	assert_int(h.state().count).is_equal(1)


func test_a_save_between_the_hit_and_the_death_loads_to_the_same_states_and_bytes() -> void:
	var a: MissionHarness = _make()
	_hit(a, MINE)
	_hit(a, MINE, VICTIM_2)
	var b: MissionHarness = _make()
	assert_bool(b.runtime.deserialize(a.runtime.serialize())).is_true()
	b.view.now = a.view.now
	for h: MissionHarness in [a, b]:
		h.step([], 5)
		_die(h, WING)
	assert_int(b.state().count).is_equal(1)
	assert_int(b.state().count).is_equal(a.state().count)
	assert_bool(a.runtime.serialize() == b.runtime.serialize()).is_true()


func test_a_hit_without_damage_and_a_finished_objective_leave_no_mark() -> void:
	var h: MissionHarness = _make()
	_hit(h, MINE, VICTIM, 0.0)
	assert_dict(h.runtime._ctx.marks).is_empty()
	_hit(h, MINE)
	_die(h, WING)
	assert_dict(h.runtime._ctx.marks).is_empty()     # dropped at the victim's death
	_hit(h, MINE, VICTIM_2)
	_die(h, MINE, VICTIM_2)
	assert_int(h.state().status).is_equal(DONE)
	h.step()
	assert_dict(h.runtime._ctx.marks).is_empty()
