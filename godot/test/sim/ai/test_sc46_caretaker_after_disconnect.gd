extends GdUnitTestSuite
## SC-46 caretaker_after_disconnect (05 s11.2, s9; AI-29): a human drops at 5:00; `adjutant_caretaker` takes the slot at
## 7:00 (+-1 tick) and nothing is planned before; the reconnect at 9:00 stops it on the same tick.

const HZ: int = Ai29Kit.HZ
const MIN: int = Ai29Kit.MIN


func test_sc46_caretaker_starts_after_the_grace_and_stops_on_reconnect() -> void:
	var hook: Ai29Kit.Hook = Ai29Kit.Hook.new()
	var w: SimWorld = Ai29Kit.world(hook)
	var adj: Adjutant = hook.driver.adjutant()
	var started: int = -1
	var stopped: int = -1
	while w.tick() < 10 * MIN:
		if w.tick() == 5 * MIN:
			w.remove_player(0)
			w.economy().economy.credit(0, 2000, 1000)
		if w.tick() == 9 * MIN:
			w.add_player(0, 0, &"vanguard", PlayerTable.KIND_HUMAN)
		var t: int = w.tick()
		var _a: int = Ai29Kit.run(w, 1)
		if started < 0 and adj.caretaker(0):
			started = t
		if started >= 0 and stopped < 0 and not adj.caretaker(0):
			stopped = t
	var rec: Ai29Kit.Recorder = hook.rec
	print("SC-46: caretaker on at tick %d, off at %d, %d commands (first %d, last %d)" % [started, stopped, rec.cmds.size(),
			rec.ticks[0] if not rec.ticks.is_empty() else -1, rec.ticks[rec.ticks.size() - 1] if not rec.ticks.is_empty() else -1])
	assert_int(absi(started - 7 * MIN)).is_less_equal(1)
	assert_int(stopped).is_equal(9 * MIN)
	assert_int(rec.cmds.size()).is_greater(0)
	assert_int(rec.ticks[0]).is_greater_equal(started)
	assert_int(rec.ticks[rec.ticks.size() - 1]).is_less(9 * MIN)
	assert_int(rec.alerts).is_greater(0)
	assert_int(adj.profile_of(0)).is_equal(-1)
