extends GdUnitTestSuite
## AI-28 (05 s11.2): SC-42 commander_rate_cap. An Easy bot on cradle, the real AiSession driver (CommandGovernor on the tier row:
## 20 commands per minute, cap 2 per think), 10 minutes: no 60 s sliding window ever holds more than 20 of its commands
## (02 s15 promise), counted at the CommandSink (every submit of the tick, whatever the sim answered). The control run
## (the stand-in cap, no governor) shows the window would otherwise be broken, so the assertion is the governor's doing.
## The same run at Normal / Hard / Brutal (3 minutes each) holds 40 / 80 / 150.

const HZ: int = Ai23Kit.HZ
const MAP: String = "res://content/maps/cradle"
const MIN: int = 60 * HZ


static func _content() -> ContentSet:
	return Ai16Kit.content()


# A world with one bot (slot 0, `tier`; its team topped up every 10 s) and an idle slot 2; returns the per-tick submit counts of `ticks` ticks.
func _run(tier: int, ticks: int, governed: bool) -> PackedInt32Array:
	var w: SimWorld = Ai23Kit.world(42, &"cradle", true, &"vanguard", &"vanguard", true, _content())
	var d: AiDriver = AiSession.make(_content(), w.terrain(), MAP, Rng.new(42), PackedInt32Array([0, 1]))
	assert_object(d).is_not_null()
	if not governed:
		var cb: CommanderBrain = d.bot_brain() as CommanderBrain
		cb.set_governor(null)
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
	var counts: PackedInt32Array = _run(0, 10 * MIN, true)
	var peak: int = _peak(counts)
	var total: int = 0
	for c: int in counts:
		total += c
	print("SC-42 Easy: peak %d per 60 s window, %d commands in 10 min" % [peak, total])
	assert_int(peak).override_failure_message("Easy peaked at %d commands in a 60 s window" % peak).is_less_equal(20)
	assert_int(peak).override_failure_message("the bot never came near the cap: the scenario proves nothing").is_greater_equal(15)
	assert_int(total).is_greater(40)


func test_sc42_control_without_the_governor_breaks_the_window() -> void:
	var peak: int = _peak(_run(0, 10 * MIN, false))
	print("SC-42 control (stand-in cap): peak %d per 60 s window" % peak)
	assert_int(peak).override_failure_message("the control never exceeded 20: the scenario does not exercise the cap").is_greater(20)


func test_sc42_every_tier_holds_its_promised_rate() -> void:
	var cap: PackedInt32Array = PackedInt32Array([20, 40, 80, 150])
	for t: int in [1, 2, 3]:
		var peak: int = _peak(_run(t, 3 * MIN, true))
		print("SC-42 tier %d: peak %d (cap %d)" % [t, peak, cap[t]])
		assert_int(peak).override_failure_message("tier %d peaked at %d" % [t, peak]).is_less_equal(cap[t])
