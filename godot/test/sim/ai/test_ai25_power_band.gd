extends GdUnitTestSuite
## AI-25 acceptance (05 s7.5 Power, s13 AI-25): a 10-minute solo bot (shipped driver, `AiSession.make`, Normal, cradle slot
## 0) keeps power, the team's finished supply / demand (`SimView.power_balance`, the uncapped ratio the
## Power rule reads), in [1.0, 1.6] for >= 90 % of the seconds, on each doctrine's standard and greedy book. The rush
## book is measured and printed only: its Outpost at ~2:00 (+5 supply) meets a base demand of 20 inside the book phase,
## which the reactive rules do not run in (05 s7.3), so ~1.85 until the hand-over (see the PR, Open items).
## timing: runaway guards only (R0 B.17 A-97)

const HZ: int = 30
const RUN_S: int = 600
const LOW: float = 1.0
const HIGH: float = 1.6
const SHARE: float = 0.9
const MEASURED_ONLY: Array[StringName] = [&"vanguard_rush"]


func test_ten_minute_solo_bot_keeps_power_in_band() -> void:
	for book: OpeningBook in Ai23Kit.shipped_books():
		var share: float = _run(book)
		if not MEASURED_ONLY.has(book.id):
			assert_float(share).override_failure_message("%s: power in [1.0, 1.6] %.0f %% of the time" % [book.id, share * 100.0]).is_greater_equal(SHARE)


# The share of the run's seconds with supply / demand in [LOW, HIGH] (no demand counts as in band).
func _run(book: OpeningBook) -> float:
	var w: SimWorld = Ai27Kit.world(25, PackedInt32Array([0]), [book.doctrine])
	var d: AiDriver = Ai27Kit.driver(w, PackedInt32Array([0]), 1, 1)
	var cb: CommanderBrain = Ai27Kit.commander(d)
	var only: Array[OpeningBook] = [book]
	cb.set_books(only)
	var inb: int = 0
	for _s: int in RUN_S:
		var _h: int = Ai27Kit.run(w, HZ)
		var pb: Vector2 = w.view().power_balance(0)
		var r: float = pb.x / pb.y if pb.y > 0.0 else LOW
		inb += 1 if r >= LOW and r <= HIGH else 0
	var e: EconomyManager = cb.economy
	prints("AI-25 power band", book.id, inb, "/", RUN_S, "s; final", w.view().power_balance(0), "; reactive builds",
			e.st_builds.slice(0, 8), "; outpost jobs", e.expansion.st_placed[0])
	return float(inb) / float(RUN_S)
