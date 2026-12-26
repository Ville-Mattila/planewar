extends GdUnitTestSuite
## AI-60 scenarios (05 s5.7, sim_ai/MODULE.md GF2): ground units on routes whose A* search takes longer than the old
## one-second wait. On the shipped maps every ordered unit waits for its one search, then drives and arrives, with no
## strike and no second request: several drives queued at once on `rimewater`, one long drive on `cradle` and on
## `anvil` (with a repath in mid-drive), a bot's siege, and a save during the search. A unit that asks for a place it cannot
## reach, or dies while it waits, holds up nobody. The sim runs the shipped defs and path budget.

const HZ: int = 30
const OLD_WAIT: int = 30                   ## the wait after which a search was a strike and started again before AI-60
const RIMEWATER_DRIVES: Array[Vector3] = [Vector3(0, 1, 0.3), Vector3(0, 2, 0.5), Vector3(2, 3, 0.4), Vector3(4, 5, 0.4),
	Vector3(1, 6, 0.35)]                    ## start slot, slot it heads for, share of the way (1.4-4.9 km)

var _w: SimWorld
var _d: AiDriver
var _c: CrawlerBrain
var _h: HarvesterBrain


# A world on `map` with both ground brains.
func _world(map: StringName) -> void:
	_w = Ai18Kit.world(null, 7, map)
	_d = AiDriver.new(Rng.new(3))
	_configure(_d)
	_w.set_ai_hook(_d)


func _configure(d: AiDriver) -> void:
	var c: ContentSet = Ai16Kit.content()
	_c = Ai18Kit.brain(_w.terrain())
	_h = Ai16Kit.brain()
	_h.bind_fields(_w.economy().harvest.fields)
	Ai18Kit.configure(d, _c)
	d.set_brain(Ai16Kit.cls(), _h)
	d.set_overlay_params(Ai16Kit.cls(), OverlayParams.for_ground(Ai16Kit.ap(), c.rules, c.rules.tick_hz))
	d.set_terrain(_w.terrain())


# The centre of the first path cell passable for a Crawler on a spiral around `dir`.
func _spot(dir: Vector3) -> Vector3:
	var g: PathGrid = _w._pathing.grid
	var side: Vector3 = dir.cross(Vector3.UP).normalized()
	for k: int in 4000:
		var cell: int = PathGrid.cell_of((dir + side.rotated(dir, float(k) * 2.399963) * 0.003 * sqrt(float(k))).normalized())
		if g.passable(cell, PathGrid.limit_q_of(Pathing.mask_for(Ai18Kit.def().max_slope_deg))):
			return g.center_dir(cell)
	return dir


# {id, slot, goal}: `def` of player 0 at the start of `drive`, under the player's MOVE to its end.
func _send(def: StringName, map: StringName, drive: Vector3) -> Dictionary:
	var sites: MapSites = Ai23Kit.sites(map)
	var from: Vector3 = _spot(sites.slot_dir(int(drive.x)))
	var goal: Vector3 = _w.terrain().surface_point(_spot(from.slerp(sites.slot_dir(int(drive.y)), drive.z)))
	var p: Vector3 = _w.terrain().surface_point(from)
	var id: int = Ai17Kit.spawn_many(_w, def, 0, p, Vector3.ZERO, DartKit.heading(p, goal))
	OverlayKit.ok(_w, Command.order(0, PackedInt32Array([id]), OrderSpec.make(OrderSpec.Kind.MOVE, 0, goal)))
	return {"id": id, "slot": EntityId.slot(id), "goal": goal}


func _arrived(u: Dictionary) -> bool:
	var id: int = u["id"]
	var goal: Vector3 = u["goal"]
	return GroundFollower.flat(_w.view().pos(id), goal) <= _c.prm.ground.arrive_m + 1.0 and _w.view().vel(id).length() < 0.01


# Steps until every unit of `units` stands on its goal (or `limit_s`); returns the longest wait on a ticket in ticks. A
# waiting unit keeps its MOVE order and its mode.
func _drive(units: Array[Dictionary], limit_s: int) -> int:
	var wait: PackedInt32Array = PackedInt32Array()
	var _r: int = wait.resize(units.size())
	var longest: int = 0
	var left: int = units.size()
	while left > 0 and limit_s > 0:
		for _k: int in HZ:
			Ai16Kit.step(_w)
			for i: int in units.size():
				var s: int = units[i]["slot"]
				if _d.state.path_ticket[s] < 0:
					continue
				wait[i] += 1
				longest = maxi(longest, wait[i])
				if _d.state.mode[s] != AiTag.Tag.MOVE or _w.view().order_head(units[i]["id"] as int).kind != OrderSpec.Kind.MOVE:
					fail("unit %d left its MOVE while it waited" % i)
		limit_s -= 1
		left = 0
		for u: Dictionary in units:
			left += 0 if _arrived(u) else 1
	for i: int in units.size():
		assert_bool(_arrived(units[i])).override_failure_message("unit %d is %.0f m short" % [i,
			_w.view().pos(units[i]["id"] as int).distance_to(units[i]["goal"] as Vector3)]).is_true()
	return longest


func test_rimewater_drives_queued_at_once_all_start_and_arrive() -> void:
	_world(&"rimewater")
	var units: Array[Dictionary] = []
	for drive: Vector3 in RIMEWATER_DRIVES:
		units.append(_send(&"siege_crawler", &"rimewater", drive))
	units.append(_send(&"harvester", &"rimewater", Vector3(6, 1, 0.35)))
	units.append(_send(&"harvester", &"rimewater", Vector3(7, 4, 0.3)))
	var longest: int = _drive(units, 900)
	assert_int(longest).is_greater(10 * OLD_WAIT)
	assert_int(_w._pathing.requests).is_equal(units.size())            # one search each, never started again
	assert_int(_c.stats_strikes + _h.stats_strikes).is_equal(0)


func test_a_long_drive_arrives_on_cradle() -> void:
	_world(&"cradle")
	var units: Array[Dictionary] = [_send(&"siege_crawler", &"cradle", Vector3(0, 2, 0.3))]
	var _l: int = _drive(units, 900)
	assert_int(_w._pathing.requests).is_equal(1)
	assert_int(_c.stats_strikes).is_equal(0)


# The long drive on `anvil`, with the route blocked on the way: a second search, no strike, and it arrives.
func test_a_long_drive_blocked_on_the_way_is_searched_again_and_arrives_on_anvil() -> void:
	_world(&"anvil")
	var u: Dictionary = _send(&"siege_crawler", &"anvil", Vector3(0, 2, 0.4))
	Ai16Kit.step(_w, 30 * HZ)
	var s: int = u["slot"]
	assert_bool(_d.state.path.has(s)).is_true()
	var route: PackedVector3Array = _d.state.path[s]
	var at: int = PathGrid.cell_of(route[_d.state.ground.idx[s] + 20])           # ~700 m ahead
	_w._pathing.set_weight(at, PathGrid.W_BLOCKED)
	var units: Array[Dictionary] = [u]
	assert_int(_drive(units, 900)).is_greater(OLD_WAIT)                          # the second search is a long one, too
	assert_int(_w._pathing.requests).is_equal(2)
	assert_int(_c.stats_strikes).is_equal(0)


# Saved while a cell search runs and another ticket is queued: the restored match equals the continuous one for 300 ticks,
# in which the searches end and the units drive off.
func test_a_save_during_a_search_continues_byte_for_byte() -> void:
	_world(&"rimewater")
	var a: Dictionary = _send(&"siege_crawler", &"rimewater", Vector3(0, 2, 0.5))
	var b: Dictionary = _send(&"harvester", &"rimewater", Vector3(6, 1, 0.35))
	Ai16Kit.step(_w, 2 * OLD_WAIT)
	assert_int(_w._pathing.pending()).is_equal(2)
	var bytes: PackedByteArray = _w.serialize()
	var d2: AiDriver = AiDriver.new(Rng.new(3))
	_configure(d2)
	var w2: SimWorld = SimWorld.deserialize(bytes, Ai16Kit.content(), d2)
	assert_object(w2).is_not_null()
	d2.set_terrain(w2.terrain())
	assert_bool(w2.serialize() == bytes).is_true()
	for k: int in 300:
		Ai16Kit.step(_w)
		Ai16Kit.step(w2)
		if k % 30 == 29:
			assert_bool(w2.serialize() == _w.serialize()).override_failure_message("tick %d" % k).is_true()
	assert_int(_w._pathing.pending()).is_equal(0)
	for u: Dictionary in [a, b]:
		assert_bool(d2.state.path.has(u["slot"] as int)).is_true()


# A Commander bot's script ATTACKs a Refinery 4.7 km from its Siege Crawler: the search for the way to the firing spot is a
# long one; the Crawler keeps SIEGE while it waits, drives to the spot and shells the target.
func test_a_bot_siege_starts_drives_and_shells() -> void:
	var map: StringName = &"rimewater"
	_w = Ai23Kit.world(34, map, true)
	var c: ContentSet = Ai16Kit.content()
	c.build_orders.append(BuildOrderDef.from_dict({"id": "ai60_siege", "status": "core", "tags": [], "mode": "replace",
			"reactive": false, "steps": [{"do": "wave", "defs": {"siege_crawler": 1}, "target": "tag:mark"}]}))
	_d = AiSession.make(c, _w.terrain(), "res://content/maps/rimewater", Rng.new(52), PackedInt32Array([0, 1]))
	c.build_orders.pop_back()
	assert_bool(_d.set_bot_script(0, &"ai60_siege")).is_true()
	_w.set_ai_hook(_d)
	var sites: MapSites = Ai23Kit.sites(map)
	var from: Vector3 = _spot(sites.slot_dir(0))
	var at: Vector3 = _spot(from.slerp(sites.slot_dir(2), 0.5))
	var t: int = IntelKit.spawn(_w, &"refinery", 2, 1, _w.terrain().surface_point(at))
	var side: Vector3 = at.cross(from).normalized()
	var _m: int = IntelKit.spawn(_w, &"sensor_mast", 0, 0, _w.terrain().surface_point(at.rotated(side, 0.05)))   # 300 m off: sees it
	var id: int = IntelKit.spawn(_w, &"siege_crawler", 0, 0, _w.terrain().surface_point(from))
	_w.store().hp[EntityId.slot(t)] = 1000000.0
	_d.add_bot(0, &"normal")
	(_d.bot_brain() as CommanderBrain).director.set_tag(&"mark", t, at)
	var s: int = EntityId.slot(id)
	var ammo: int = _w.view().ammo(id)
	var wait: int = 0
	var ticket: int = -1
	while _w.tick() < 1200 * HZ and _w.view().ammo(id) == ammo:
		Ai16Kit.step(_w)
		var tk: int = _d.state.path_ticket[s]
		if tk < 0:
			continue
		wait += 1
		assert_bool(ticket < 0 or tk == ticket).is_true()                          # one search, never started again
		ticket = tk
		assert_int(_w.view().ai_tag(id)).is_equal(AiTag.Tag.SIEGE)
	assert_int(wait).is_greater(OLD_WAIT)
	assert_int(_w.view().ammo(id)).is_less(ammo)
	assert_int(_w.view().order_head(id).target).is_equal(t)
	assert_float(_w.view().pos(id).distance_to(_w.view().pos(t))).is_between(950.0, 1200.0)


# Eight players on `cradle` with a Refinery and four mining Harvesters each, and one Siege Crawler on a cell too steep for it,
# under a MOVE into a pocket walled in by wrecks, given again whenever it fails (AI-59: UNREACHABLE at the third strike): it asks
# again and again, and the Harvesters do not wait for it. (Before the
# fix every such search took a minute, and a Harvester's cached request started it over: 29 of 32 never got a route.)
func test_a_move_that_cannot_be_reached_does_not_hold_up_the_harvesters_of_eight_players() -> void:
	_world(&"cradle")
	var sites: MapSites = Ai23Kit.sites(&"cradle")
	var pa: Pathing = _w._pathing
	var at: Vector3 = _steep_spot(sites.slot_dir(0))
	var goal: Vector3 = _spot(at.slerp(sites.slot_dir(1), 0.3))
	for c: int in Sphere.neighbours8(PathGrid.cell_of(goal), PathGrid.N):
		pa.set_weight(c, PathGrid.W_BLOCKED)
	var harvesters: PackedInt32Array = PackedInt32Array()
	for p: int in 8:
		if p > 2:
			_w.add_player(p, p % 2, &"", PlayerTable.KIND_BOT)
		var home: Vector3 = _spot(sites.slot_dir(p))
		var side: Vector3 = home.cross(Vector3.UP).normalized()
		var team: int = _w._players.team[p]
		var _f: int = IntelKit.spawn(_w, &"refinery", p, team, _w.terrain().surface_point(home))
		for k: int in 4:
			var d: Vector3 = _spot(home.rotated(side.rotated(home, float(k) * PI * 0.5), 0.015))
			var _a: bool = harvesters.push_back(EntityId.slot(IntelKit.spawn(_w, &"harvester", p, team, _w.terrain().surface_point(d))))
	var from: Vector3 = _w.terrain().surface_point(at)
	var crawler: int = Ai17Kit.spawn_many(_w, &"siege_crawler", 0, from, Vector3.ZERO, DartKit.heading(from, goal))
	var wait: PackedInt32Array = PackedInt32Array()
	var _r: int = wait.resize(harvesters.size())
	var routed: Dictionary[int, bool] = {}
	var longest: int = 0
	var asked: int = 0
	for _t: int in 90 * HZ:
		if _w.view().order_head(crawler) == null:
			OverlayKit.ok(_w, Command.order(0, PackedInt32Array([crawler]), OrderSpec.make(OrderSpec.Kind.MOVE, 0, _w.terrain().surface_point(goal))))
		Ai16Kit.step(_w)
		asked += 1 if _d.state.path_ticket[EntityId.slot(crawler)] >= 0 else 0
		for i: int in harvesters.size():
			var s: int = harvesters[i]
			wait[i] = wait[i] + 1 if _d.state.path_ticket[s] >= 0 else 0
			longest = maxi(longest, wait[i])
			if _d.state.path.has(s):
				routed[s] = true
	prints("SC long routes: longest Harvester wait", longest, "ticks; Crawler waited", asked, "strikes", _c.stats_strikes)
	assert_int(_c.stats_strikes).is_greater(0)                                   # it asked, and was told no
	assert_int(routed.size()).is_equal(harvesters.size())
	assert_int(longest).is_less(3 * HZ)


# The centre of a cell too steep for a Siege Crawler, beside a passable one, on a spiral around `dir`.
func _steep_spot(dir: Vector3) -> Vector3:
	var g: PathGrid = _w._pathing.grid
	var lq: int = PathGrid.limit_q_of(Pathing.mask_for(Ai18Kit.def().max_slope_deg))
	var side: Vector3 = dir.cross(Vector3.UP).normalized()
	for k: int in range(200, 8000):
		var cell: int = PathGrid.cell_of((dir + side.rotated(dir, float(k) * 2.399963) * 0.003 * sqrt(float(k))).normalized())
		if g.passable(cell, lq):
			continue
		for i: int in 4:
			if g.passable(g.neighbour_cell(cell, i), lq):
				return g.center_dir(cell)
	fail("no steep cell beside a passable one")
	return dir


# The Siege Crawler whose long search runs is killed: its ticket is released in the same step and the next unit's search runs.
func test_a_unit_that_dies_while_it_waits_leaves_the_queue() -> void:
	_world(&"rimewater")
	var a: Dictionary = _send(&"siege_crawler", &"rimewater", Vector3(0, 2, 0.5))
	Ai16Kit.step(_w, OLD_WAIT)                                                   # the Crawler is at the head
	var b: Dictionary = _send(&"harvester", &"rimewater", Vector3(6, 1, 0.35))
	Ai16Kit.step(_w, OLD_WAIT)
	var ticket: int = _d.state.path_ticket[a["slot"] as int]
	assert_int(_w._pathing.status(ticket)).is_equal(Pathing.ST_PENDING)
	assert_int(_w._pathing.pending()).is_equal(2)
	OverlayKit.ok(_w, CommandPayload.debug_set(0, a["id"] as int, CommandPayload.SET_KILL, 0.0))
	Ai16Kit.step(_w, 3)
	assert_bool(_w.view().alive(a["id"] as int)).is_false()
	assert_int(_w._pathing.status(ticket)).is_equal(Pathing.ST_UNKNOWN)
	assert_int(_w._pathing.pending()).is_equal(1)
	assert_bool(_d.state.ground.dropped.is_empty()).is_true()
	assert_bool(_d.state.path_ticket[b["slot"] as int] >= 0).is_true()
