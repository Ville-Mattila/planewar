extends GdUnitTestSuite
## AI-27 contract (05 s7.6; sim_ai/commander/MODULE.md MM1-MM6): `MilitaryParams` from the shipped `military` block (ticks,
## per-tier rows, class bits, reach) and its null paths; `Squad` bytes and losses; `ForcePool.pick` (nearest first,
## the reach rule on fuel for raids and on a full tank for sieges, need / minimum / cap, nothing kept on a failure) and
## `reach_max`; `MilitaryManager` book raid requests and S4 bytes; `CommanderBrain` FORMAT 2 carries the military
## section; R0 A-184: an empty `muster` builds params and the manager issues no PRODUCE; MM6: the defence response
## GUARDs the hottest own structure with the free fighters near it, past a hotter Harvester-only cell (a world, `think`
## called on a recording sink).

const HZ: int = 30
const SLOTS: PackedInt32Array = [0, 2]


## Records every command; accepts all (the manager's view of the sim; nothing reaches the world).
class RecSink extends CommandSinkBase:
	var cmds: Array[Command] = []

	func submit(cmd: Command) -> CommandResult:
		cmds.append(cmd)
		var r: CommandResult = CommandResult.new()
		r.code = CommandResult.Code.ACCEPTED
		return r


func _block() -> Dictionary:
	return (Ai16Kit.content().bot_blocks["military"] as Dictionary).duplicate(true)


func _prm() -> MilitaryParams:
	return MilitaryParams.from_dict(_block(), Ai16Kit.content(), HZ)


func _def(id: StringName) -> int:
	return int(Ai16Kit.content().entity_index[id])


func _manager() -> MilitaryManager:
	return MilitaryManager.new(_prm(), Ai23Kit.sites(), 60.0, HZ, Ai16Kit.content().entity_index)


func test_params_from_the_shipped_block() -> void:
	var p: MilitaryParams = _prm()
	assert_object(p).is_not_null()
	var b: Dictionary = _block()
	assert_int(p.raid_every(2)).is_equal(roundi(float((b["raid_period_s"] as Array)[2]) * HZ))
	assert_int(p.siege_every(0)).is_equal(roundi(float((b["siege_period_s"] as Array)[0]) * HZ))
	assert_int(p.squads_of(3)).is_equal(int((b["concurrent_squads"] as Array)[3]))
	assert_int(p.squads_of(9)).is_equal(p.squads_of(3))                    # clamped to the table
	assert_int(p.form_ticks).is_equal(roundi(float(b["form_timeout_s"]) * HZ))
	var dart: int = _def(&"dart")
	var bomber: int = _def(&"bomber")
	assert_int(p.cls[dart] & MilitaryParams.CLS_RAID).is_equal(MilitaryParams.CLS_RAID)
	assert_int(p.cls[dart] & MilitaryParams.CLS_SIEGE).is_equal(MilitaryParams.CLS_SIEGE)
	assert_int(p.cls[dart] & MilitaryParams.CLS_FIGHTER).is_equal(MilitaryParams.CLS_FIGHTER)
	assert_int(p.cls[bomber] & MilitaryParams.CLS_ESCORT).is_equal(0)      # order_rules: no ESCORT for the Bomber
	assert_int(p.cls[_def(&"harvester")]).is_equal(0)
	var sd: ShipDef = FlightTestKit.ship(&"dart")
	assert_float(p.reach[dart]).is_equal_approx(sd.v_cruise * sd.fuel_s * float(b["reach_frac"]) * 0.5, 0.01)
	assert_float(p.strength[dart]).is_greater(0.0)
	assert_float(p.strength[dart]).is_less_equal(float(b["strength_cap_dps"]))
	assert_float(p.raid_w[_def(&"harvester")]).is_greater(0.0)
	assert_int(p.muster_defs.size()).is_equal((b["muster"] as Dictionary).size())
	assert_int(p.core_def).is_equal(_def(&"core"))


func test_params_null_on_a_missing_key_or_an_unknown_def() -> void:
	for k: String in MilitaryParams.KEYS:
		var b: Dictionary = _block()
		b.erase(k)
		assert_object(MilitaryParams.from_dict(b, Ai16Kit.content(), HZ)).override_failure_message(k).is_null()
	var bad: Dictionary = _block()
	bad["siege_classes"] = ["harvester"]                                     # not a ship
	assert_object(MilitaryParams.from_dict(bad, Ai16Kit.content(), HZ)).is_null()
	var tiers: Dictionary = _block()
	tiers["raid_period_s"] = [10, 10]                                         # four tiers
	assert_object(MilitaryParams.from_dict(tiers, Ai16Kit.content(), HZ)).is_null()
	var span: Dictionary = _block()
	span["siege_max_members"] = Squad.MAX_MEMBERS + 1                         # one ORDER carries the squad
	assert_object(MilitaryParams.from_dict(span, Ai16Kit.content(), HZ)).is_null()


func _squad() -> Squad:
	var q: Squad = Squad.new()
	q.kind = Squad.Kind.SIEGE
	q.slot = 4
	q.target = 1048600
	q.target_pos = Vector3(1.5, -2.25, 6001.125)
	q.rally = Vector3(-3.0, 4.5, 6200.75)
	q.band = ThreatMap.AIR_LOW
	q.plan_risk = 42.5
	q.value0 = 900.0
	q.lost = 150.0
	q.members = PackedInt32Array([1048601, 1048602, 2097155])
	q.member_value = PackedFloat32Array([150.0, 300.0, 450.0])
	q.leader = 2097155
	q.defender = 1048700
	q.launched = 4000
	q.enter(Squad.State.STRIKE, 4500)
	q.issued = true
	q.aborted = true
	return q


func test_squad_bytes_round_trip_and_refuse_junk() -> void:
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	_squad().write(b)
	var bytes: PackedByteArray = b.data_array
	assert_int(bytes.size()).is_equal(Squad.HEADER_BYTES + 8 * 3)
	var r: StreamPeerBuffer = StreamPeerBuffer.new()
	r.data_array = bytes
	var q: Squad = Squad.read(r)
	assert_object(q).is_not_null()
	var b2: StreamPeerBuffer = StreamPeerBuffer.new()
	q.write(b2)
	assert_bool(b2.data_array == bytes).is_true()
	assert_int(q.state).is_equal(Squad.State.STRIKE)
	assert_bool(q.aborted and q.issued and not q.struck).is_true()
	var t: StreamPeerBuffer = StreamPeerBuffer.new()
	t.data_array = bytes.slice(0, bytes.size() - 4)
	assert_object(Squad.read(t)).is_null()
	var junk: PackedByteArray = bytes.duplicate()
	junk[1] = 9                                                               # no such state
	var j: StreamPeerBuffer = StreamPeerBuffer.new()
	j.data_array = junk
	assert_object(Squad.read(j)).is_null()


func test_squad_drop_counts_only_deaths_and_clears_the_leader() -> void:
	var q: Squad = _squad()
	q.drop(2, true)                       # the leader dies
	assert_float(q.lost).is_equal(600.0)
	assert_int(q.leader).is_equal(0)
	q.drop(0, false)                      # leaves (possessed, ordered by a human, flying home): no loss
	assert_float(q.lost).is_equal(600.0)
	assert_int(q.members.size()).is_equal(1)
	assert_bool(q.has(1048602)).is_true()


# A pool of `defs` along +Y from +X at `d_m`, fuel01 `fuel`, filled by hand (`load` needs a world).
func _pool(p: MilitaryParams, defs: Array[int], d_m: Array[float], fuel: Array[float]) -> ForcePool:
	var pool: ForcePool = ForcePool.new(p)
	for k: int in defs.size():
		pool.id[k] = 1048576 + k + 1
		pool.def[k] = defs[k]
		var a: float = d_m[k] / Sphere.PLANET_RADIUS
		pool.pos[k] = Vector3(cos(a), sin(a), 0.0) * Sphere.PLANET_RADIUS
		pool.power[k] = p.strength[defs[k]]
		pool.fuel[k] = fuel[k]
		pool.taken[k] = 0
	pool.n = defs.size()
	return pool


func test_pick_is_nearest_first_with_need_minimum_and_cap() -> void:
	var p: MilitaryParams = _prm()
	var dart: int = _def(&"dart")
	var pool: ForcePool = _pool(p, [dart, dart, dart, dart], [900.0, 100.0, 500.0, 300.0], [1.0, 1.0, 1.0, 1.0])
	var at: Vector3 = Vector3.RIGHT * Sphere.PLANET_RADIUS
	var out: PackedInt32Array = PackedInt32Array()
	assert_int(pool.pick(at, 1000.0, MilitaryParams.CLS_RAID, -1, 0.0, 2, 4, false, out)).is_equal(2)
	assert_bool(out == PackedInt32Array([pool.id[1], pool.id[3]])).is_true()   # nearest two, the minimum
	assert_float(pool.strength(MilitaryParams.CLS_RAID, -1)).is_equal_approx(2.0 * p.strength[dart], 0.01)
	var need: float = 1.5 * p.strength[dart]
	assert_int(pool.pick(at, 1000.0, MilitaryParams.CLS_RAID, -1, need, 1, 4, false, out)).is_equal(2)
	assert_int(pool.pick(at, 1000.0, MilitaryParams.CLS_RAID, -1, 0.0, 1, 4, false, out)).is_equal(0)   # none left
	var fresh: ForcePool = _pool(p, [dart, dart], [100.0, 200.0], [1.0, 1.0])
	assert_int(fresh.pick(at, 1000.0, MilitaryParams.CLS_RAID, -1, 9.0 * p.strength[dart], 1, 4, false, out)).is_equal(0)
	assert_int(out.size()).is_equal(0)
	assert_int(fresh.taken[0] + fresh.taken[1]).is_equal(0)                   # a failed pick keeps nothing
	assert_int(fresh.pick(at, 1000.0, MilitaryParams.CLS_SIEGE, -1, 0.0, 1, 1, true, out)).is_equal(1)   # the cap


func test_reach_counts_fuel_for_raids_and_a_full_tank_for_sieges() -> void:
	var p: MilitaryParams = _prm()
	var dart: int = _def(&"dart")
	var pool: ForcePool = _pool(p, [dart, dart], [100.0, 200.0], [0.5, 1.0])
	var at: Vector3 = Vector3.RIGHT * Sphere.PLANET_RADIUS
	var far: float = 0.75 * p.reach[dart]                                     # beyond half a tank, inside a full one
	var out: PackedInt32Array = PackedInt32Array()
	assert_float(pool.reach_max(MilitaryParams.CLS_RAID, false)).is_equal_approx(p.reach[dart], 0.01)
	assert_int(pool.pick(at, far, MilitaryParams.CLS_RAID, -1, 0.0, 2, 4, false, out)).is_equal(0)
	assert_int(pool.pick(at, far, MilitaryParams.CLS_RAID, -1, 0.0, 1, 4, false, out)).is_equal(1)
	assert_int(out[0]).is_equal(pool.id[1])
	var p2: ForcePool = _pool(p, [dart, dart], [100.0, 200.0], [0.5, 0.5])
	assert_float(p2.reach_max(MilitaryParams.CLS_SIEGE, false)).is_equal_approx(0.5 * p.reach[dart], 0.01)
	assert_float(p2.reach_max(MilitaryParams.CLS_SIEGE, true)).is_equal_approx(p.reach[dart], 0.01)
	assert_int(p2.pick(at, far, MilitaryParams.CLS_SIEGE, -1, 0.0, 2, 4, true, out)).is_equal(2)


func test_a_book_raid_request_names_its_target_and_squad() -> void:
	var mm: MilitaryManager = _manager()
	mm.request_raid(2, &"harvester_line", &"dart:4")
	assert_int(mm._req_def[2]).is_equal(_def(&"harvester"))
	assert_int(mm._req_with[2]).is_equal(_def(&"dart"))
	assert_int(mm._req_n[2]).is_equal(4)
	mm.request_raid(4, &"nothing_known", &"")
	assert_int(mm._req_def[4]).is_equal(-1)                                  # any target, the default squad
	assert_int(mm._req_n[4]).is_equal(0)
	assert_int(mm._req_def[0]).is_equal(MilitaryManager.NO_REQUEST)


func test_manager_bytes_round_trip_reset_and_refuse_junk() -> void:
	var mm: MilitaryManager = _manager()
	mm.request_raid(2, &"harvester_line", &"dart:4")
	mm._squads.append(_squad())
	var q2: Squad = _squad()
	q2.slot = 2
	q2.kind = Squad.Kind.RAID
	mm._squads.append(q2)
	mm._next_siege[4] = 9000
	var bytes: PackedByteArray = mm.serialize()
	var b: MilitaryManager = _manager()
	assert_bool(b.deserialize(bytes)).is_true()
	assert_bool(b.serialize() == bytes).is_true()
	assert_int(b.squads_of(4).size()).is_equal(1)
	assert_int(b.squads_of(2).size()).is_equal(1)
	assert_int(b._next_siege[4]).is_equal(9000)
	assert_bool(b.deserialize(bytes.slice(0, bytes.size() - 3))).is_false()
	assert_int(b.squads_of(4).size()).is_equal(0)                            # nothing kept
	var junk: PackedByteArray = bytes.duplicate()
	junk[0] = MilitaryManager.FORMAT + 1
	assert_bool(b.deserialize(junk)).is_false()
	assert_bool(b.deserialize(PackedByteArray())).is_true()                  # empty: the start state
	assert_bool(b.serialize() == _manager().serialize()).is_true()


# AI-33b: the 64-bit squad floats restore bit-exact (a float32 write rounds these); FORMAT 1 (float32) bytes are refused.
func test_squad_floats_round_trip_exactly_and_format_1_is_refused() -> void:
	assert_int(MilitaryManager.FORMAT).is_equal(2)
	assert_int(Squad.HEADER_BYTES).is_equal(98)
	var q: Squad = _squad()
	q.plan_risk = 193.022163391113
	q.value0 = 900.000000123
	q.lost = 150.000000456
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	q.write(b)
	var r: StreamPeerBuffer = StreamPeerBuffer.new()
	r.data_array = b.data_array
	var got: Squad = Squad.read(r)
	assert_bool(got.plan_risk == q.plan_risk and got.value0 == q.value0 and got.lost == q.lost).is_true()
	var mm: MilitaryManager = _manager()
	var old: PackedByteArray = mm.serialize()
	old[0] = 1
	assert_bool(mm.deserialize(old)).is_false()


func test_the_commander_bytes_carry_the_military_section() -> void:
	var slots: PackedInt32Array = PackedInt32Array([0, 2])
	var w: SimWorld = Ai27Kit.world(27, slots, [&"vanguard", &"bulwark"])
	var d: AiDriver = Ai27Kit.driver(w, slots, 2)
	var _h: int = Ai27Kit.run(w, 3 * HZ)
	var cb: CommanderBrain = Ai27Kit.commander(d)
	assert_object(cb.military).is_not_null()
	cb.military.request_raid(0, &"harvester_line", &"dart:2")
	var bytes: PackedByteArray = cb.serialize()
	assert_int(bytes[0]).is_equal(CommanderBrain.FORMAT)
	assert_int(CommanderBrain.FORMAT).is_equal(4)
	var w2: SimWorld = Ai27Kit.world(27, slots, [&"vanguard", &"bulwark"])
	var cb2: CommanderBrain = Ai27Kit.commander(Ai27Kit.driver(w2, slots, 2))
	assert_bool(cb2.deserialize(bytes)).is_true()
	assert_bool(cb2.serialize() == bytes).is_true()
	assert_int(cb2.military._req_n[0]).is_equal(2)
	var old: PackedByteArray = bytes.duplicate()
	old[0] = 1                                                                # FORMAT 1 (no military section)
	assert_bool(cb2.deserialize(old)).is_false()
	assert_int(cb2.military._req_n[0]).is_equal(0)                            # a refusal resets the manager


func test_an_empty_muster_builds_params_and_produces_nothing() -> void:
	var b: Dictionary = _block()
	b["muster_reserve_ore"] = 0                                               # the funds the book leaves never block it
	b["muster"] = {}
	var p: MilitaryParams = MilitaryParams.from_dict(b, Ai16Kit.content(), HZ)
	assert_object(p).is_not_null()
	assert_int(p.muster_defs.size()).is_equal(0)
	var w: SimWorld = Ai27Kit.world(27, SLOTS, [&"vanguard", &"bulwark"])
	var d: AiDriver = Ai27Kit.driver(w, SLOTS, 2)
	var _h: int = Ai27Kit.run(w, 3 * HZ)
	var index: Dictionary = Ai16Kit.content().entity_index
	var empty: RecSink = _think_twice(w, d, MilitaryManager.new(p, Ai23Kit.sites(), 60.0, HZ, index))
	assert_int(_count(empty, Command.Kind.PRODUCE)).is_equal(0)
	b["muster"] = {"scout": 2}                                                # control: a muster produces on the same state
	var q: MilitaryParams = MilitaryParams.from_dict(b, Ai16Kit.content(), HZ)
	var some: RecSink = _think_twice(w, d, MilitaryManager.new(q, Ai23Kit.sites(), 60.0, HZ, index))
	assert_int(_count(some, Command.Kind.PRODUCE)).is_greater(0)


# R0 A-184 / AI-26: the shipped file's `muster` is {} (the production manager's rosters drive production): the manager
# built on the shipped block, unchanged, issues no PRODUCE (the control above shows a non-empty muster does on this state).
func test_the_shipped_muster_issues_no_produce() -> void:
	var b: Dictionary = _block()
	assert_dict(b["muster"] as Dictionary).is_empty()
	var p: MilitaryParams = MilitaryParams.from_dict(b, Ai16Kit.content(), HZ)
	assert_object(p).is_not_null()
	assert_int(p.muster_defs.size()).is_equal(0)
	var w: SimWorld = Ai27Kit.world(27, SLOTS, [&"vanguard", &"bulwark"])
	var d: AiDriver = Ai27Kit.driver(w, SLOTS, 2)
	var _h: int = Ai27Kit.run(w, 3 * HZ)
	var m: MilitaryManager = MilitaryManager.new(p, Ai23Kit.sites(), 60.0, HZ, Ai16Kit.content().entity_index)
	var rec: RecSink = _think_twice(w, d, m)
	assert_int(_count(rec, Command.Kind.PRODUCE)).is_equal(0)
	assert_int(m.st_musters[0]).is_equal(0)


func test_the_defence_response_guards_the_hottest_structure() -> void:
	var w: SimWorld = Ai27Kit.world(27, SLOTS, [&"vanguard", &"bulwark"], &"skirmish", PackedInt32Array(), true)
	var d: AiDriver = Ai27Kit.driver(w, SLOTS, 2)
	var team: int = w.view().player_state(0).team
	var perc: Perception = d.perception(team)
	var _h: int = Ai27Kit.run(w, 2 * HZ)
	var core: int = _own_core(perc)
	assert_int(core).is_not_equal(-1)
	var c: ContentSet = Ai16Kit.content()
	var up: Vector3 = perc.own_pos[core].normalized()
	for k: int in 2:
		var dir: Vector3 = (up + Sphere.tangent_frame(up).x * (float(k + 1) * 400.0 / Sphere.PLANET_RADIUS)).normalized()
		var at: Vector3 = dir * (Sphere.PLANET_RADIUS + w.terrain().height_at(dir) + 150.0)
		var cmd: Command = CommandPayload.debug_spawn(0, int(c.entity_index[&"dart"]), 0, team, at, Vector3.ZERO,
				Sphere.tangent_frame(dir).y)
		assert_int(w.apply_command(cmd).code).is_equal(CommandResult.Code.ACCEPTED)
	_h = Ai27Kit.run(w, 2 * HZ)
	core = _own_core(perc)
	var calm: RecSink = _think_once(w, d, _manager())
	assert_int(_guards(calm, 0)).is_equal(0)                                  # no pressure: no GUARD
	var tmap: ThreatMap = d.threat_map(team)
	tmap.ch[ThreatMap.AIR_DECK * ThreatMap.CELLS + perc.own_cell[core]] = 1000.0
	var bare: int = _cell_without_structures(perc)                           # a hotter own cell with no structure in it
	tmap.ch[ThreatMap.OWN_VALUE * ThreatMap.CELLS + bare] = 100.0           # (a Harvester line)
	tmap.ch[ThreatMap.AIR_DECK * ThreatMap.CELLS + bare] = 5000.0
	assert_int(tmap.hottest_own_cell()).is_equal(bare)
	var m: MilitaryManager = _manager()
	var hot: RecSink = _think_once(w, d, m)
	assert_int(_guards(hot, perc.own_id[core])).is_equal(1)
	assert_int(m.st_guards[0]).is_equal(1)
	assert_int(_order_ids(hot, OrderSpec.Kind.GUARD).size()).is_equal(2)      # both darts within defence_radius_m


# Slot 0's own-asset index of its Core in `perc`; -1 when none.
func _own_core(perc: Perception) -> int:
	return _own_of(perc, &"core")


func _cell_without_structures(perc: Perception) -> int:
	for c: int in ThreatMap.CELLS:
		var free: bool = true
		for i: int in perc.n_own:
			free = free and not (perc.own_cell[i] == c and perc.own_def[i] >= DefRanges.STRUCTURE_BASE)
		if free:
			return c
	return -1


func _own_of(perc: Perception, def: StringName) -> int:
	for i: int in perc.n_own:
		if perc.own_def[i] == _def(def):
			return i
	return -1


# `m` thinks for slot 0 (handed over) on a recording sink now and one muster period later.
func _think_twice(w: SimWorld, d: AiDriver, m: MilitaryManager) -> RecSink:
	var rec: RecSink = _think_once(w, d, m)
	_bind(w, d, rec, w.tick() + m.prm.muster_ticks)
	m.think(0, 0, 2, w.tick() + m.prm.muster_ticks, w.view(), d.perception(0), d.threat_map(0), Ai27Kit.commander(d).host, true)
	return rec


func _think_once(w: SimWorld, d: AiDriver, m: MilitaryManager) -> RecSink:
	var rec: RecSink = RecSink.new()
	_bind(w, d, rec, w.tick())
	m.think(0, 0, 2, w.tick(), w.view(), d.perception(0), d.threat_map(0), Ai27Kit.commander(d).host, true)
	return rec


func _bind(w: SimWorld, d: AiDriver, rec: RecSink, tick: int) -> void:
	var sink: CommandSink = CommandSink.new()
	sink.bind(rec)
	var done: PackedInt32Array = PackedInt32Array()                           # every prerequisite met (the sim stays the judge)
	var _r: int = done.resize(DefRanges.END)
	done.fill(1)
	Ai27Kit.commander(d).host.bind_think(w.view(), sink, d.perception(0), 0, tick, 8, done)


func _count(rec: RecSink, kind: Command.Kind) -> int:
	var n: int = 0
	for cmd: Command in rec.cmds:
		n += 1 if cmd.kind == kind else 0
	return n


# GUARD orders on `target` (0: any target).
func _guards(rec: RecSink, target: int) -> int:
	var n: int = 0
	for cmd: Command in rec.cmds:
		if cmd.kind == Command.Kind.ORDER and cmd.payload[0] == OrderSpec.Kind.GUARD:
			var k: int = cmd.payload[3]
			n += 1 if target == 0 or cmd.payload.decode_u32(4 + 4 * k) == target else 0
	return n


func _order_ids(rec: RecSink, kind: int) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for cmd: Command in rec.cmds:
		if cmd.kind == Command.Kind.ORDER and cmd.payload[0] == kind:
			for i: int in cmd.payload[3]:
				var _a: bool = out.push_back(cmd.payload.decode_u32(4 + 4 * i))
	return out
