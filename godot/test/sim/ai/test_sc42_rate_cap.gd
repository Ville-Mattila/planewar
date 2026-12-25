extends GdUnitTestSuite
## AI-28 (05 s11.2): SC-42 commander_rate_cap. An Easy bot on cradle, the real AiSession driver (CommandGovernor on the tier row:
## 20 commands per minute, cap 2 per think), 10 minutes: no 60 s sliding window ever holds more than 20 of its commands
## (02 s15 promise), counted at the CommandSink (every submit of the tick, whatever the sim answered). The control pair shows
## that the governor is what holds a window in this match: with the rate row lowered to `TIGHT` the bot stays at or under it,
## without a governor (the stand-in cap per think) it goes past. The control does not compare with 20: an ungoverned Easy bot
## sends about one command per think, 20 thinks a minute, and its own peak is 20 or 22 with the think phases (BUG-8).
## The same run at Normal / Hard / Brutal (3 minutes each) holds 40 / 80 / 150.

const HZ: int = Ai23Kit.HZ
const MAP: String = "res://content/maps/cradle"
const MIN: int = 60 * HZ
const TIGHT: int = 12          ## the control pair's commands per minute, well under the ungoverned peak
const SHIPPED: int = -1        ## `_run` rate: the tier row as shipped
const NO_GOVERNOR: int = 0


static func _content() -> ContentSet:
	return Ai16Kit.content()


# A world with one bot (slot 0, `tier`; its team topped up every 10 s) and an idle slot 2; returns the per-tick submit counts of `ticks` ticks.
# `rate`: SHIPPED, NO_GOVERNOR, or the commands per minute that replace the tier's row.
func _run(tier: int, ticks: int, rate: int) -> PackedInt32Array:
	var w: SimWorld = Ai23Kit.world(42, &"cradle", true, &"vanguard", &"vanguard", true, _content())
	var d: AiDriver = AiSession.make(_content(), w.terrain(), MAP, Rng.new(42), PackedInt32Array([0, 1]))
	assert_object(d).is_not_null()
	var cb: CommanderBrain = d.bot_brain() as CommanderBrain
	if rate == NO_GOVERNOR:
		cb.set_governor(null)
	elif rate != SHIPPED:
		cb.governor._p.rate_per_min[tier] = rate
	w.set_ai_hook(d)
	var table: PackedByteArray = AiClassTable.from_content(_content())
	for s: int in w.store().ground:
		var cls: int = AiClassTable.class_of(table, w.store().def_id[s])
		if cls != AiClassTable.NONE:
			var _r: bool = d.register(w.store().id_of(s), cls)
	d.add_bot(0, [&"easy", &"normal", &"hard", &"brutal"][tier])
	var out: PackedInt32Array = PackedInt32Array()
	for t: int in ticks:
		if t % (10 * HZ) == 0:
			w.economy().economy.credit(0, 2000, 1000)   # rich: the roster, towers and expansion all want commands, so the cap is what limits them
		w.step()
		var _e: Array[SimEvent] = w.drain_events()
		var _a: bool = out.push_back(int(d.stats()["submits"]))
	return out


# The most commands any 60 s sliding window holds.
static func _peak(per_tick: PackedInt32Array) -> int:
	var worst: int = 0
	var sum: int = 0
	for t: int in per_tick.size():
		sum += per_tick[t]
		if t >= MIN:
			sum -= per_tick[t - MIN]
		worst = maxi(worst, sum)
	return worst


func test_sc42_easy_bot_never_exceeds_twenty_commands_a_minute_in_ten_minutes() -> void:
	var counts: PackedInt32Array = _run(0, 10 * MIN, SHIPPED)
	var peak: int = _peak(counts)
	var total: int = 0
	for c: int in counts:
		total += c
	print("SC-42 Easy: peak %d per 60 s window, %d commands in 10 min" % [peak, total])
	assert_int(peak).override_failure_message("Easy peaked at %d commands in a 60 s window" % peak).is_less_equal(20)
	assert_int(peak).override_failure_message("the bot never came near the cap: the scenario proves nothing").is_greater_equal(15)
	assert_int(total).is_greater(40)


func test_sc42_control_the_governor_is_what_holds_the_window() -> void:
	var free: int = _peak(_run(0, 10 * MIN, NO_GOVERNOR))
	var held: int = _peak(_run(0, 10 * MIN, TIGHT))
	print("SC-42 control: peak %d per 60 s window without a governor, %d with the row at %d" % [free, held, TIGHT])
	assert_int(free).override_failure_message("the bot never asked for more than %d: the control proves nothing" % TIGHT).is_greater(TIGHT)
	assert_int(held).is_less_equal(TIGHT)
	assert_int(held).override_failure_message("the bot never came near the lowered row").is_greater_equal(TIGHT - 2)


func test_sc42_every_tier_holds_its_promised_rate() -> void:
	var cap: PackedInt32Array = PackedInt32Array([20, 40, 80, 150])
	for t: int in [1, 2, 3]:
		var peak: int = _peak(_run(t, 3 * MIN, SHIPPED))
		print("SC-42 tier %d: peak %d (cap %d)" % [t, peak, cap[t]])
		assert_int(peak).override_failure_message("tier %d peaked at %d" % [t, peak]).is_less_equal(cap[t])
