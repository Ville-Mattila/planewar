extends GdUnitTestSuite
## UX-36: the sequencing rule under any event order (rounds 1 and 2 both failed on order). A small world model runs beside
## the prompter: after every signal the shown prompt must fit that world, a "done" record needs the beat's own signal, and
## once every objective has happened the sequence is over. Orderings are exhaustive up to EXHAUSTIVE_MAX signals, otherwise
## seeded random ones; all carry repeats, and tower missions carry possess / release events.

const EXHAUSTIVE_MAX: int = 7
const RANDOM_RUNS: int = 400
const SEED: int = 36
const IN_TOWER: StringName = &"event:possessed_tower"
const OUT_OF_TOWER: StringName = &"event:released_tower"


## The player's state as the oracle sees it, fed the same signals as the prompter.
class World:
	var ratio: Dictionary = {}
	var happened: Dictionary = {}
	var in_tower: bool = false
	var left_tower: bool = false

	func apply(p: OnboardingPrompter, signal_row: Array) -> void:
		var name: StringName = signal_row[0]
		var text: String = String(name)
		if text.begins_with("objective:"):
			var id: StringName = StringName(text.trim_prefix("objective:"))
			var r: float = signal_row[1]
			ratio[id] = maxf(r, float(str(ratio.get(id, 0.0))))
			if r >= 1.0:
				p.objective_done(id)
			else:
				p.objective_progress(id, r)
		elif name == &"input:pitch":
			var s: OnboardingStep = p.current()
			if s != null and s.pitch_probe:
				happened[name] = true
			var _inv: bool = p.on_pitch(1.0)
		else:
			if name == IN_TOWER:
				in_tower = true
				happened[name] = true
			elif name == OUT_OF_TOWER:
				if in_tower:
					happened[name] = true
					left_tower = true
				in_tower = false
			else:
				happened[name] = true
			p.notify(name)

	func covers(s: OnboardingStep) -> bool:
		var r: float = float(str(ratio.get(s.objective_id(), 0.0)))
		return r >= 1.0 or (s.total > 1 and floori(r * float(s.total) + 0.001) >= s.count)


## Every signal the mission's beats wait for, as [name, ratio].
func _signals(steps: Array[OnboardingStep]) -> Array:
	var out: Array = []
	for s: OnboardingStep in steps:
		if s.objective_id() != &"":
			out.append([s.done_on, float(s.count) / float(s.total)])
		else:
			out.append([s.done_on, 1.0])
	return out


func _has_tower_beats(steps: Array[OnboardingStep]) -> bool:
	return steps.any(func(s: OnboardingStep) -> bool: return s.done_on == IN_TOWER)


func _permutations(items: Array) -> Array:
	if items.size() <= 1:
		return [items.duplicate()]
	var out: Array = []
	for i: int in items.size():
		var rest: Array = items.duplicate()
		var first: Variant = rest.pop_at(i)
		for tail: Array in _permutations(rest):
			tail.push_front(first)
			out.append(tail)
	return out


func _shuffled(items: Array, rng: RandomNumberGenerator) -> Array:
	var out: Array = items.duplicate()
	for i: int in range(out.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var tmp: Variant = out[i]
		out[i] = out[j]
		out[j] = tmp
	return out


## Repeats of the mission's own signals and, for tower missions, loose possess / release events, at random places.
func _noise(order: Array, tower: bool, rng: RandomNumberGenerator) -> Array:
	var out: Array = order.duplicate()
	for n: int in rng.randi_range(0, 3):
		out.insert(rng.randi_range(0, out.size()), order[rng.randi_range(0, order.size() - 1)])
	if tower:
		for n: int in rng.randi_range(0, 6):
			out.insert(rng.randi_range(0, out.size()), [IN_TOWER if rng.randf() < 0.5 else OUT_OF_TOWER, 1.0])
	return out


## "" when the card fits the world after a signal, else what is wrong.
func _mismatch(p: OnboardingPrompter, w: World, steps: Array[OnboardingStep]) -> String:
	var cur: OnboardingStep = p.current()
	if cur == null:
		return ""
	var shown: OnboardingStep = p.shown()
	if shown.done_on == IN_TOWER and w.in_tower:
		return "asks to possess while in a tower"
	if (shown.done_on == OUT_OF_TOWER or shown.needs_tower) and not w.in_tower:
		return "shows %s while in no tower" % shown.id
	if cur.objective_id() != &"":
		return "%s is already covered" % cur.id if w.covers(cur) else ""
	if cur.done_on != IN_TOWER and cur.done_on != OUT_OF_TOWER and cur.done_on != &"input:pitch" and w.happened.has(cur.done_on):
		return "%s already happened" % cur.id
	for i: int in range(steps.find_custom(func(s: OnboardingStep) -> bool: return s.id == cur.id) + 1, steps.size()):
		if steps[i].objective_id() != &"":
			return "%s is past the next objective" % cur.id if w.covers(steps[i]) else ""
	return ""


## Runs one ordering (it holds every signal of the mission, so the sequence must be over at its end); "" when the rule held.
func _run(mission: StringName, order: Array) -> String:
	var steps: Array[OnboardingStep] = OnboardingBeats.steps(mission)
	var by_id: Dictionary = {}
	for s: OnboardingStep in steps:
		by_id[String(s.id)] = s
	var log: FunnelLog = FunnelLog.new()
	log.permitted = true
	var p: OnboardingPrompter = OnboardingPrompter.new(mission, log, InputClass.Kind.TOUCH)
	p.start()
	var w: World = World.new()
	for row: Array in order:
		w.apply(p, row)
		var wrong: String = _mismatch(p, w, steps)
		if wrong != "":
			return wrong
		for e: Dictionary in log.drain():
			if str(e.get("result", "")) != "done" or not e.has("step"):
				continue
			var s: OnboardingStep = by_id[str(e["step"])]
			if not (w.covers(s) if s.objective_id() != &"" else w.happened.has(s.done_on)):
				return "%s logged done without its signal" % s.id
	return "" if p.current() == null else "stuck on %s" % p.current().id


func _describe(order: Array) -> String:
	return ", ".join(order.map(func(r: Array) -> String: return "%s@%.2f" % [r[0], r[1]]))


func test_every_order_keeps_the_card_true_and_reaches_the_end() -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = SEED
	for m: StringName in OnboardingBeats.mission_ids():
		var steps: Array[OnboardingStep] = OnboardingBeats.steps(m)
		var signals: Array = _signals(steps)
		var orders: Array = []
		if signals.size() <= EXHAUSTIVE_MAX:
			for o: Array in _permutations(signals):
				orders.append(o)
				orders.append(_noise(o, _has_tower_beats(steps), rng))
		else:
			for n: int in RANDOM_RUNS:
				orders.append(_noise(_shuffled(signals, rng), _has_tower_beats(steps), rng))
		var failure: String = ""
		for o: Array in orders:
			var wrong: String = _run(m, o)
			if wrong != "":
				failure = "%s: %s after [%s]" % [m, wrong, _describe(o)]
				break
		assert_str(failure).is_equal("")


## Signals in beat order close every beat as done.
func test_beats_in_order_are_all_logged_done() -> void:
	for m: StringName in OnboardingBeats.mission_ids():
		var log: FunnelLog = FunnelLog.new()
		log.permitted = true
		var p: OnboardingPrompter = OnboardingPrompter.new(m, log, InputClass.Kind.TOUCH)
		p.start()
		var w: World = World.new()
		for row: Array in _signals(OnboardingBeats.steps(m)):
			w.apply(p, row)
		for e: Dictionary in log.events():
			if e.has("step") and e["phase"] == "end":
				assert_str(str(e["result"])).override_failure_message("%s %s" % [m, e["step"]]).is_equal("done")
		assert_object(p.current()).is_null()


func test_tower_left_before_queue_asks_to_possess_again() -> void:
	var p: OnboardingPrompter = OnboardingPrompter.new(&"m03_hands_off", FunnelLog.new(), InputClass.Kind.TOUCH)
	p.start()
	p.objective_done(&"o_release")
	p.notify(IN_TOWER)
	p.notify(OUT_OF_TOWER)
	for id: StringName in [&"o_solar", &"o_turret", &"o_queue"]:
		p.objective_done(id)
	assert_str(String(p.current().id)).is_equal("possess")
	p.notify(IN_TOWER)
	assert_str(String(p.shown().id)).is_equal("raiders")
	p.notify(OUT_OF_TOWER)
	assert_str(String(p.current().id)).is_equal("raiders")
	assert_str(String(p.shown().id)).is_equal("possess")


func test_a_flip_never_done_is_logged_passed() -> void:
	var log: FunnelLog = FunnelLog.new()
	log.permitted = true
	var p: OnboardingPrompter = OnboardingPrompter.new(&"m02_two_kill_speeds", log, InputClass.Kind.TOUCH)
	p.start()
	for id: StringName in [&"o_drones", &"o_beacons", &"o_rearm"]:
		p.objective_done(id)
	var results: Dictionary = {}
	for e: Dictionary in log.events():
		if e.has("result"):
			results[e["step"]] = e["result"]
	assert_str(str(results["flip"])).is_equal("passed")
	assert_str(str(results["rearm"])).is_equal("done")
