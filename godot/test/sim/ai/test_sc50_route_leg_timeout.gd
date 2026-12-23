extends GdUnitTestSuite
## AI-34 SC-50 (05 s7.10; commander/scripted/MODULE.md SD4): the flight clock of a route leg, with the shipped driver and a
## Siege Crawler. A leg it cannot finish is skipped with one warning at its cap or, far sooner, at the limit its length
## gives, both across a save; a long leg it is still driving under the shipped values is left alone.

const HZ: int = 30
const SLOT: int = 2
const SHORT_S: float = 40.0
const LONG_DRIVE_S: float = 600.0

var _warnings: Array[String] = []


func before_test() -> void:
	_warnings.clear()
	Log.set_sink(_capture)


func after_test() -> void:
	Log.set_sink(Callable())


func _capture(level: int, _tag: StringName, msg: String) -> void:
	if level == Log.Level.WARN and msg.begins_with("script "):
		_warnings.append(msg)


# A shipped driver with `steps` as slot 2's script; `timeout_s` > 0 replaces the shipped `leg_timeout_s`.
func _driver(w: SimWorld, steps: Array, timeout_s: float) -> AiDriver:
	var c: ContentSet = Ai16Kit.content()
	var shipped: Dictionary = c.bot_blocks["opening_book"]
	if timeout_s > 0.0:
		var short: Dictionary = shipped.duplicate()
		short["leg_timeout_s"] = timeout_s
		c.bot_blocks["opening_book"] = short
	c.build_orders.append(BuildOrderDef.from_dict({"id": "sc50_leg", "status": "core", "tags": [], "mode": "replace",
			"reactive": false, "steps": steps}))
	var d: AiDriver = AiSession.make(c, w.terrain(), "res://content/maps/cradle", Rng.new(52), PackedInt32Array([0, 1]))
	c.build_orders.pop_back()
	c.bot_blocks["opening_book"] = shipped
	assert_bool(d.set_bot_script(SLOT, &"sc50_leg")).is_true()
	return d


# {w, cb, id}: a crawler of slot 2 near its start, flying the script's one wave (route `via`) and then a ping.
func _rig(via: String, at: Vector3, timeout_s: float, then: Vector3 = Vector3.ZERO) -> Dictionary:
	var w: SimWorld = Ai23Kit.world(34, &"cradle", true)
	var route: Array = [via] if then == Vector3.ZERO else [via, "tag:then"]
	var steps: Array = [{"do": "wave", "defs": {"siege_crawler": 1}, "target": "enemy_start", "route": route},
			{"do": "ping", "ping": "ATTACK_HERE", "to": "enemy_start"}]
	var d: AiDriver = _driver(w, steps, timeout_s)
	w.set_ai_hook(d)
	d.add_bot(SLOT, &"normal")
	var cb: CommanderBrain = d.bot_brain() as CommanderBrain
	cb.director.set_tag(&"far", 0, at)
	if then != Vector3.ZERO:
		cb.director.set_tag(&"then", 0, then)
	var base: Vector3 = Ai23Kit.sites().slot_dir(SLOT)
	var id: int = IntelKit.spawn(w, &"siege_crawler", SLOT, 1, IntelKit.at(w, base, 150.0, 150.0, 0.0))
	return {"w": w, "cb": cb, "id": id, "steps": steps, "at": at}


# The first point on a ring 2 km from slot 2 that is too steep for a Crawler to stand on.
func _wall() -> Vector3:
	var w: SimWorld = Ai23Kit.world(34, &"cradle", false)
	var base: Vector3 = Ai23Kit.sites().slot_dir(SLOT)
	var side: Vector3 = base.cross(Vector3.UP).normalized()
	for ring: int in range(20, 60):
		for k: int in 72:
			var dir: Vector3 = base.rotated(side.rotated(base, TAU * float(k) / 72.0), 100.0 * float(ring) / Sphere.PLANET_RADIUS)
			if w.terrain().slope_deg_at_dir(dir) > 30.0:
				return dir
	return Vector3.ZERO


func _step(w: SimWorld) -> void:
	w.step()
	var _e: Array[SimEvent] = w.drain_events()


func test_a_leg_a_crawler_cannot_finish_is_skipped_with_one_warning_and_a_save_keeps_the_clock() -> void:
	var at: Vector3 = _wall()
	assert_bool(at != Vector3.ZERO).is_true()
	var r: Dictionary = _rig("tag:far", at, SHORT_S)
	var w: SimWorld = r["w"]
	var cb: CommanderBrain = r["cb"]
	var id: int = r["id"]
	var slot: ScriptSlot = cb.director.slot_of(SLOT)
	while slot.run.issued == 0 and w.view().tick() < 5 * HZ:
		_step(w)
	var sent: int = w.view().tick()
	for _t: int in 20 * HZ:
		_step(w)
	assert_int(slot.run.issued).is_equal(1)
	var bytes: PackedByteArray = w.serialize()   # during the wait
	var steps: Array = r["steps"]
	var d2: AiDriver = _driver(w, steps, SHORT_S)
	var w2: SimWorld = SimWorld.deserialize(bytes, Ai23Kit.content(), d2)
	assert_object(w2).is_not_null()
	assert_int(_warnings.size()).is_equal(0)
	var skipped: int = -1
	for _t: int in 40 * HZ:
		_step(w)
		_step(w2)
		if skipped < 0 and slot.run.cursor > 0:
			skipped = w.view().tick()
	assert_bool(w2.serialize() == w.serialize()).is_true()
	assert_float(float(skipped - sent) / HZ).is_between(SHORT_S, SHORT_S + 3.0)
	assert_int(slot.run.outcome[0]).is_equal(BookRun.DONE)
	assert_int(slot.run.outcome[1]).is_equal(BookRun.DONE)   # the script went on
	assert_int(w.view().order_head(id).kind).is_equal(OrderSpec.Kind.ATTACK)
	assert_int(_warnings.size()).is_equal(2)   # one per world: the original and the restored one
	assert_str(_warnings[0]).contains("sc50_leg").contains("step 0").contains("tag:far")
	assert_str(_warnings[1]).is_equal(_warnings[0])


func test_a_short_leg_times_out_long_before_the_cap_also_across_a_save() -> void:
	var at: Vector3 = _wall()
	var r: Dictionary = _rig("tag:far", at, 0.0)
	var w: SimWorld = r["w"]
	var cb: CommanderBrain = r["cb"]
	var slot: ScriptSlot = cb.director.slot_of(SLOT)
	while slot.run.issued == 0 and w.view().tick() < 5 * HZ:
		_step(w)
	var sent: int = w.view().tick()
	var p: BookParams = Ai23Kit.params()
	var length: float = w.view().pos(r["id"]).normalized().angle_to(at) * Sphere.PLANET_RADIUS
	assert_float(float(slot.run.rejects)).is_between(length - 20.0, length + 20.0)
	var limit: float = p.leg_slack_s + p.leg_factor * float(slot.run.rejects) / Ai23Kit.content().ground_units[1].ground_speed
	assert_float(limit).is_less(p.leg_timeout_s * 0.5)
	for _t: int in 20 * HZ:
		_step(w)
	var bytes: PackedByteArray = w.serialize()   # during the wait
	var steps: Array = r["steps"]
	var d2: AiDriver = _driver(w, steps, 0.0)
	var w2: SimWorld = SimWorld.deserialize(bytes, Ai23Kit.content(), d2)
	assert_object(w2).is_not_null()
	var skipped: int = -1
	while w.view().tick() - sent < roundi((limit + 10.0) * HZ):
		_step(w)
		_step(w2)
		if skipped < 0 and slot.run.cursor > 0:
			skipped = w.view().tick()
	assert_bool(w2.serialize() == w.serialize()).is_true()
	assert_float(float(skipped - sent) / HZ).is_between(limit - 2.0, limit + 3.0)
	assert_int(slot.run.outcome[1]).is_equal(BookRun.DONE)
	assert_int(_warnings.size()).is_equal(2)
	assert_str(_warnings[1]).is_equal(_warnings[0])


func test_the_leg_after_a_skipped_one_is_measured_from_where_the_wave_is() -> void:
	var at: Vector3 = _wall()
	var near: Vector3 = at.slerp(Ai23Kit.sites().slot_dir(SLOT), 0.1)   # 200 m short of the point nobody reaches
	var r: Dictionary = _rig("tag:far", at, 0.0, near)
	var w: SimWorld = r["w"]
	var cb: CommanderBrain = r["cb"]
	var id: int = r["id"]
	var slot: ScriptSlot = cb.director.slot_of(SLOT)
	while w.view().tick() < 2000 * HZ and slot.run.issued < 2:
		_step(w)
	var p: BookParams = Ai23Kit.params()
	var speed: float = Ai23Kit.content().ground_units[1].ground_speed
	var length: float = w.view().pos(id).normalized().angle_to(near) * Sphere.PLANET_RADIUS
	assert_float(float(slot.run.rejects)).is_between(length - 20.0, length + 20.0)
	var sent: int = w.view().tick()
	while w.view().tick() < 2000 * HZ and slot.run.issued == 2:
		_step(w)
	# the drive takes longer than the limit of the 200 m between the two points, and it arrives
	var between: float = at.angle_to(near) * Sphere.PLANET_RADIUS
	assert_float(float(w.view().tick() - sent) / HZ).is_greater(p.leg_slack_s + p.leg_factor * between / speed)
	assert_float(w.view().pos(id).normalized().angle_to(near) * Sphere.PLANET_RADIUS).is_less(60.0)
	assert_int(slot.run.outcome[0]).is_equal(BookRun.DONE)
	assert_int(_warnings.size()).is_equal(1)
	assert_str(_warnings[0]).contains("tag:far")


func test_a_slow_crawler_on_a_long_leg_is_not_cut_off() -> void:
	var at: Vector3 = Ai23Kit.sites().slot_dir(SLOT).slerp(Ai23Kit.sites().slot_dir(0), 0.6)
	var r: Dictionary = _rig("tag:far", at, 0.0)
	var w: SimWorld = r["w"]
	var cb: CommanderBrain = r["cb"]
	var id: int = r["id"]
	var slot: ScriptSlot = cb.director.slot_of(SLOT)
	var sent: int = -1
	while w.view().tick() < 2000 * HZ and slot.run.cursor == 0:
		_step(w)
		if sent < 0 and slot.run.issued > 0:
			sent = w.view().tick()
	assert_float(float(w.view().tick() - sent) / HZ).is_greater(LONG_DRIVE_S)
	assert_int(slot.run.outcome[0]).is_equal(BookRun.DONE)
	assert_float(w.view().pos(id).normalized().angle_to(at) * Sphere.PLANET_RADIUS).is_less(60.0)
	assert_int(_warnings.size()).is_equal(0)


func test_the_leg_timeout_must_be_positive() -> void:
	var block: Dictionary = (Ai16Kit.content().bot_blocks["opening_book"] as Dictionary).duplicate()
	assert_object(BookParams.from_dict(block)).is_not_null()
	for key: String in ["leg_timeout_s", "leg_slack_s", "leg_factor"]:
		var bad: Dictionary = block.duplicate()
		bad[key] = 0.0
		assert_object(BookParams.from_dict(bad)).is_null()
