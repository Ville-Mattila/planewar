extends GdUnitTestSuite
## AI-27 acceptance soak (05 s13 AI-27): a 4-bot, 20-minute free-for-all on cradle built the shipped way
## (`AiSession.make`, shipped defs; slots 0 / 2 / 4 / 6, doctrines vanguard / bulwark / foundry / vanguard, Hard
## cadence, seed 27): every bot launches at least 3 raids and at least 1 siege. Prints the per-bot counts (raids
## launched / reached STRIKE, sieges launched / reached STRIKE, aborts fired in INGRESS / in STRIKE, muster PRODUCE
## commands, defence GUARDs),
## cross-team hits and the wall time. Dev-box soak (about 7 min wall in 2026-12); nightly job `soak-gdunit`, not in the PR gdUnit shards (CI proves the raid
## launch in test/sim/ai/test_ai27_raid_launch.gd).
## timing: wall time is report-only (R0 B.17 A-97)

const MINUTES: int = 20
const SLOTS: PackedInt32Array = [0, 2, 4, 6]


func test_four_bots_raid_and_siege_in_twenty_minutes() -> void:
	var docs: Array[StringName] = [&"vanguard", &"bulwark", &"foundry", &"vanguard"]
	var w: SimWorld = Ai27Kit.world(27, SLOTS, docs)
	var d: AiDriver = Ai27Kit.driver(w, SLOTS, SLOTS.size())
	var mm: MilitaryManager = Ai27Kit.military(d)
	var hits: int = 0
	var t0: int = Time.get_ticks_msec()
	for m: int in MINUTES:
		hits += Ai27Kit.run(w, 60 * Ai27Kit.HZ)
		if (m + 1) % 5 == 0:
			print("AI-27 soak min %d wall %d ms hits %d %s" % [m + 1, Time.get_ticks_msec() - t0, hits, _line(mm)])
	for slot: int in SLOTS:
		assert_int(mm.st_raids[slot]).override_failure_message("slot %d raids %d" % [slot, mm.st_raids[slot]]).is_greater_equal(3)
		assert_int(mm.st_sieges[slot]).override_failure_message("slot %d sieges %d" % [slot, mm.st_sieges[slot]]).is_greater_equal(1)


func _line(mm: MilitaryManager) -> String:
	var s: String = ""
	for slot: int in SLOTS:
		s += "| s%d raids %d/%d sieges %d/%d aborts %d/%d musters %d guards %d " % [slot, mm.st_raids[slot],
				mm.st_raid_strikes[slot], mm.st_sieges[slot], mm.st_siege_strikes[slot],
				mm.st_aborts[slot] - mm.st_aborts_strike[slot], mm.st_aborts_strike[slot], mm.st_musters[slot], mm.st_guards[slot]]
	return s
