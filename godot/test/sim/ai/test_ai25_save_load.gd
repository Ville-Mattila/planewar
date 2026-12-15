extends GdUnitTestSuite
## AI-25 EC7 (S4, 05 s7.5 inside SC-47's rule): two bots built the shipped way (`AiSession.make`, cradle slots 0 and 2,
## vanguard / bulwark, Hard) are saved through `SimWorld.serialize()` after the hand-over, at 5:30 (the reactive economy
## and the deferred Expansion pair running) and at 8:00 (towers, pads, Outpost job behind them). The bytes are restored
## into a fresh `AiSession.make` driver (configured as a session does, before deserialize); the restored world then runs
## 60 s beside the continuous one. Pass: the AI bytes round-trip, and the full S4 bytes match every 5 ticks.
## timing: runaway guards only (R0 B.17 A-97)

const SLOTS: PackedInt32Array = [0, 2]
const AFTER_TICKS: int = 60 * Ai27Kit.HZ
const EVERY: int = 5


func test_restore_after_the_hand_over_continues_byte_identical() -> void:
	for save_s: int in [330, 480]:
		var w: SimWorld = Ai27Kit.world(25, SLOTS, [&"vanguard", &"bulwark"])
		var d: AiDriver = Ai27Kit.driver(w, SLOTS, SLOTS.size())
		var _h: int = Ai27Kit.run(w, save_s * Ai27Kit.HZ)
		var cb: CommanderBrain = Ai27Kit.commander(d)
		for slot: int in SLOTS:
			assert_bool(cb.run_of(slot).done).override_failure_message("slot %d still in its book at %d s" % [slot, save_s]).is_true()
		assert_int(cb.economy.st_thinks).is_greater(0)
		var bytes: PackedByteArray = w.serialize()
		var teams: PackedInt32Array = PackedInt32Array([0, 1])
		var d2: AiDriver = AiSession.make(Ai27Kit.content(), w.terrain(), Ai27Kit.MAP, Rng.new(5), teams)
		assert_object(d2).is_not_null()
		var w2: SimWorld = SimWorld.deserialize(bytes, Ai27Kit.content(), d2)
		assert_object(w2).override_failure_message("restore refused at %d s" % save_s).is_not_null()
		d2.set_terrain(w2.terrain())
		assert_bool(d2.serialize() == d.serialize()).override_failure_message("AI bytes do not round-trip at %d s" % save_s).is_true()
		assert_bool(w2.serialize() == bytes).is_true()
		var cb2: CommanderBrain = Ai27Kit.commander(d2)
		assert_bool(cb2.economy.serialize() == cb.economy.serialize()).is_true()
		for k: int in AFTER_TICKS:
			w.step()
			w2.step()
			var _x: Array[SimEvent] = w.drain_events()
			var _y: Array[SimEvent] = w2.drain_events()
			if k % EVERY == 0:
				assert_bool(w2.serialize() == w.serialize()).override_failure_message("S4 bytes diverge at +%d ticks (saved %d s)" % [k, save_s]).is_true()
		assert_bool(d2.serialize() == d.serialize()).is_true()
		assert_int(cb2.economy.st_thinks).is_greater(0)
