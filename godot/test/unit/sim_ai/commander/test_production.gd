extends GdUnitTestSuite
## AI-26 contract (05 s7.7; R0 A-183, A-184): `BotProfileDef` rosters typed by content, `ProductionParams` from the
## tier rows, `ProductionManager` (largest deficit fraction first, factory and queue room, queued items count, the
## row's Ore / Ice reserves, the unit cap rest, one PRODUCE per think, the S4 bytes), the roster rule's place in
## `EconomyManager` (RULE_ROSTER, FORMAT 2) and the shipped file (muster `{}`, no PRODUCE from `MilitaryManager`).

const HZ: int = 30
const SLOT: int = 0


class QView extends SimView:
	var arc: int = 1
	var queue: PackedInt32Array = PackedInt32Array()
	var reads: int = 0

	func match_arc() -> int:
		return arc

	func production_queue(_factory: int) -> PackedInt32Array:
		reads += 1
		return queue


class PHost extends CommanderHost:
	var produced: PackedInt32Array = PackedInt32Array()
	var out: int = OpeningBook.Out.DONE
	var cap_refusal: bool = false

	func produce(def_id: int, _count: int) -> int:
		if cmds_left <= 0:
			return OpeningBook.Out.WAIT
		cmds_left -= 1
		if out == OpeningBook.Out.DONE:
			var _a: bool = produced.push_back(def_id)
		elif cap_refusal:
			st_by_code[CommandResult.Code.REJECTED_CAP] += 1
		return out


var _c: ContentSet
var _pp: ProductionParams
var _pm: ProductionManager
var _cnt: EconomyCount
var _v: QView
var _h: PHost


func before_test() -> void:
	_c = Ai16Kit.content()
	_pp = ProductionParams.from_content(_c)
	_pm = ProductionManager.new(_pp, 2, 90 * HZ)
	_cnt = EconomyCount.new(_c)
	_cnt.first[_d(&"shipyard")] = 1001
	_cnt.first[_d(&"vehicle_bay")] = 1002
	_v = QView.new()
	_h = PHost.new(_c, Ai23Kit.params(), Ai23Kit.planner(), HZ)
	_h.cmds_left = 3


func _d(id: StringName) -> int:
	return int(_c.entity_index[id])


func _think(tick: int = 1000, tier: int = 1, ore: float = 5000.0, ice: float = 1000.0) -> float:
	return _pm.think(SLOT, tier, tick, _v, _cnt, ore, ice, _h)


# R0 A-183: the rosters are typed fields of the tier rows.
func test_the_tier_rows_carry_typed_rosters() -> void:
	var rows: Dictionary = {}
	for b: BotProfileDef in _c.bot_profiles:
		rows[b.id] = b
	for t: String in ProductionParams.TIERS:
		assert_bool(rows.has(StringName(t))).is_true()
	var normal: BotProfileDef = rows[&"normal"]
	assert_int(normal.ore_reserve).is_equal(200)
	assert_int(normal.ice_reserve).is_equal(150)
	assert_int(normal.think_period_ticks).is_equal(30)
	assert_str(String(normal.promise)).is_equal("normal")
	var expand: Dictionary = normal.roster_of(MatchArc.Arc.EXPAND)
	assert_int(int(expand["dart"])).is_equal(6)
	assert_int(int(expand["lancer"])).is_equal(2)
	assert_int(int(expand["harvester"])).is_equal(6)
	assert_dict(normal.roster_of(7)).is_empty()
	assert_array(normal.errors).is_empty()
	assert_array(normal.unknown).is_empty()


func test_params_flatten_the_rosters_without_the_harvester() -> void:
	var r: int = ProductionParams.row_of(1, MatchArc.Arc.EXPAND)
	assert_int(_pp.row_size[r]).is_equal(5)                                    # dart lancer bomber scout hauler
	var got: Dictionary = {}
	for j: int in _pp.row_size[r]:
		got[_pp.def[_pp.row_start[r] + j]] = _pp.want[_pp.row_start[r] + j]
	assert_int(got[_d(&"dart")]).is_equal(6)
	assert_bool(got.has(_d(&"harvester"))).is_false()                          # the economy rule's (set_replenish)
	assert_float(_pp.ore_reserve[1]).is_equal(200.0)
	assert_float(_pp.ice_reserve[1]).is_equal(150.0)
	assert_int(_pp.factory[_d(&"dart")]).is_equal(_d(&"shipyard"))
	assert_int(_pp.factory[_d(&"siege_crawler")]).is_equal(_d(&"vehicle_bay"))
	assert_float(_pp.cost_ore[_d(&"lancer")]).is_equal(300.0)
	assert_int(ProductionParams.row_of(9, 9)).is_equal(15)                      # clamped


func test_params_refuse_a_missing_row_an_unknown_class_and_a_structure() -> void:
	var texts: Dictionary = {}
	for f: String in DirAccess.get_files_at(FlightTestKit.REAL_DEFS_DIR):
		if f.ends_with(".json"):
			texts[f] = FileAccess.get_file_as_string(FlightTestKit.REAL_DEFS_DIR + f)
	var top: Dictionary = JSON.parse_string(str(texts["bot_profiles.json"]))
	for bad: String in ["warp_drive", "refinery"]:
		var t2: Dictionary = texts.duplicate()
		var top2: Dictionary = top.duplicate(true)
		(((top2["bot_profiles"] as Array)[0] as Dictionary)["rosters"] as Dictionary)["open"] = {bad: 2}
		t2["bot_profiles.json"] = JSON.stringify(top2)
		assert_object(ProductionParams.from_content(ContentLoader.build(t2, {}))).override_failure_message(bad).is_null()
	var t3: Dictionary = texts.duplicate()
	var top3: Dictionary = top.duplicate(true)
	(top3["bot_profiles"] as Array).remove_at(3)                                 # no brutal row (the adjutant rows follow it)
	t3["bot_profiles.json"] = JSON.stringify(top3)
	assert_object(ProductionParams.from_content(ContentLoader.build(t3, {}))).is_null()


func test_the_class_with_the_largest_deficit_fraction_goes_first() -> void:
	_cnt.have[_d(&"dart")] = 3                                                  # 3 of 6: 0.5
	_cnt.have[_d(&"lancer")] = 1                                                # 1 of 2: 0.5 (ties: the earlier entry)
	_cnt.have[_d(&"bomber")] = 0                                                # 1 of 1 missing: 1.0
	_cnt.have[_d(&"scout")] = 1
	_cnt.have[_d(&"hauler")] = 1
	_cnt.first[_d(&"hangar")] = 1003
	var cost: float = _think()
	assert_array(Array(_h.produced)).is_equal([_d(&"bomber")])
	assert_float(cost).is_equal(450.0)
	assert_int(_pm.st_queued[SLOT]).is_equal(1)
	assert_int(_h.cmds_left).is_equal(2)                                        # one command a think


func test_a_tie_goes_to_the_earlier_roster_entry() -> void:
	_cnt.have[_d(&"dart")] = 3
	_cnt.have[_d(&"lancer")] = 1
	for id: StringName in [&"bomber", &"scout", &"hauler"]:
		_cnt.have[_d(id)] = 9
	var _c1: float = _think()
	assert_array(Array(_h.produced)).is_equal([_d(&"dart")])


func test_a_met_roster_queues_nothing() -> void:
	for id: StringName in [&"dart", &"lancer", &"bomber", &"scout", &"hauler"]:
		_cnt.have[_d(id)] = 20
	assert_float(_think()).is_equal(0.0)
	assert_int(_h.produced.size()).is_equal(0)
	assert_int(_h.cmds_left).is_equal(3)


func test_queued_items_count_toward_the_deficit_and_a_full_queue_waits() -> void:
	for id: StringName in [&"lancer", &"bomber", &"scout", &"hauler"]:
		_cnt.have[_d(id)] = 20
	_cnt.have[_d(&"dart")] = 4                                                  # 2 short
	_v.queue = PackedInt32Array([_d(&"dart"), _d(&"dart")])                     # 2 queued: the deficit is covered
	assert_float(_think()).is_equal(0.0)
	_v.queue = PackedInt32Array([_d(&"dart")])                                  # 1 queued, room for one more
	assert_float(_think()).is_equal(150.0)
	_h.produced.clear()
	_v.queue = PackedInt32Array([_d(&"lancer"), _d(&"lancer")])                 # queue_max 2: no room
	assert_float(_think()).is_equal(0.0)
	assert_int(_h.produced.size()).is_equal(0)


func test_a_missing_factory_passes_to_the_next_class() -> void:
	_cnt.first[_d(&"shipyard")] = 0                                             # no Shipyard: ships wait
	assert_float(_think()).is_equal(0.0)
	var roster: Dictionary = {_d(&"siege_crawler"): 2}
	Ai26Kit.set_roster(_pm, 1, roster)
	assert_float(_think()).is_equal(450.0)                                      # the Vehicle Bay's class
	assert_array(Array(_h.produced)).is_equal([_d(&"siege_crawler")])


func test_the_tiers_reserves_stay_after_the_cost() -> void:
	for id: StringName in [&"lancer", &"bomber", &"scout", &"hauler"]:
		_cnt.have[_d(id)] = 20
	_cnt.have[_d(&"dart")] = 0
	assert_float(_think(1000, 1, 349.0)).is_equal(0.0)                          # 349 - 150 = 199 < ore_reserve 200
	assert_float(_think(1000, 1, 350.0)).is_equal(150.0)                        # 200 left: allowed
	_cnt.have[_d(&"dart")] = 0
	for id: StringName in [&"lancer", &"bomber", &"scout", &"hauler"]:
		_cnt.have[_d(id)] = 0
	_h.produced.clear()
	assert_array(Array(_h.produced)).is_empty()
	Ai26Kit.set_roster(_pm, 1, {_d(&"bomber"): 1})                              # 450 Ore + 50 Ice
	_cnt.first[_d(&"hangar")] = 1003
	assert_float(_think(1000, 1, 5000.0, 199.0)).is_equal(0.0)                  # Ice 199 - 50 < ice_reserve 150
	assert_float(_think(1000, 1, 5000.0, 200.0)).is_equal(450.0)


func test_the_roster_follows_the_match_arc_and_the_tier() -> void:
	_v.arc = MatchArc.Arc.OPEN                                                  # normal open: dart 3 scout 1 hauler 1
	_cnt.have[_d(&"dart")] = 3
	_cnt.have[_d(&"scout")] = 1
	_cnt.have[_d(&"hauler")] = 1
	assert_float(_think()).is_equal(0.0)
	_v.arc = MatchArc.Arc.EXPAND
	assert_float(_think()).is_greater(0.0)                                      # expand wants 6 Darts
	_h.produced.clear()
	_cnt.have[_d(&"dart")] = 9
	_cnt.have[_d(&"lancer")] = 9
	_cnt.have[_d(&"bomber")] = 9
	assert_float(_think(1000, 1)).is_equal(0.0)                                 # normal expand met
	assert_float(_think(1000, 3)).is_greater(0.0)                               # brutal wants 10 Darts, 4 Lancers


func test_a_unit_cap_refusal_rests_the_slot() -> void:
	_h.out = OpeningBook.Out.WAIT
	_h.cap_refusal = true
	assert_float(_think(1000)).is_equal(0.0)
	assert_int(_pm.st_cap_rests[SLOT]).is_equal(1)
	assert_int(_h.cmds_left).is_equal(2)                                        # the refused command was spent
	_h.cmds_left = 3
	_h.out = OpeningBook.Out.DONE
	assert_float(_think(1000 + 90 * HZ - 1)).is_equal(0.0)                      # resting
	assert_int(_h.cmds_left).is_equal(3)
	assert_float(_think(1000 + 90 * HZ)).is_greater(0.0)                        # rested: tries again
	assert_int(_pm.st_cap_rests[1]).is_equal(0)                                 # per slot


func test_no_command_budget_no_produce() -> void:
	_h.cmds_left = 0
	assert_float(_think()).is_equal(0.0)
	assert_int(_h.produced.size()).is_equal(0)


func test_pick_reads_no_command() -> void:
	var k: int = _pm.pick(SLOT, 1, MatchArc.Arc.EXPAND, 1000, _v, _cnt, 5000.0, 1000.0)
	assert_int(k).is_greater_equal(0)
	assert_int(_pp.def[k]).is_equal(_d(&"dart"))                                 # nothing owned: all 1.0, the first entry
	assert_int(_h.produced.size()).is_equal(0)
	assert_int(_pm.pick(SLOT, 1, MatchArc.Arc.EXPAND, 1000, _v, _cnt, 0.0, 0.0)).is_equal(-1)   # no funds


func test_the_rest_tick_is_s4_state() -> void:
	_h.out = OpeningBook.Out.WAIT
	_h.cap_refusal = true
	var _x: float = _think(500)
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	_pm.write(b)
	assert_int(b.data_array.size()).is_equal(ProductionManager.BYTES)
	var pm2: ProductionManager = ProductionManager.new(_pp, 2, 90 * HZ)
	var rb: StreamPeerBuffer = StreamPeerBuffer.new()
	rb.data_array = b.data_array
	assert_bool(pm2.read(rb)).is_true()
	var b2: StreamPeerBuffer = StreamPeerBuffer.new()
	pm2.write(b2)
	assert_array(Array(b2.data_array)).is_equal(Array(b.data_array))
	var short: StreamPeerBuffer = StreamPeerBuffer.new()
	short.data_array = b.data_array.slice(0, 8)
	assert_bool(pm2.read(short)).is_false()


# The roster rule in the economy manager: RULE_ROSTER masks it (an Adjutant profile without it never produces), FORMAT 2
# bytes carry the production state, an older / foreign byte string is refused.
func test_the_economy_manager_serialises_the_production_state() -> void:
	var ep: EconomyParams = EconomyParams.from_dict(_c.bot_blocks["economy"], _c, HZ)
	var e: EconomyManager = EconomyManager.new(ep, _c, Ai23Kit.sites(), Ai23Kit.planner(), Ai23Kit.params(), HZ)
	var e0: EconomyManager = EconomyManager.new(ep, _c, Ai23Kit.sites(), Ai23Kit.planner(), Ai23Kit.params(), HZ)
	e.set_production(_pm)
	var base: int = e0.serialize().size()
	assert_int(EconomyManager.FORMAT).is_equal(2)
	assert_int(EconomyManager.RULES_ALL & EconomyManager.RULE_ROSTER).is_equal(EconomyManager.RULE_ROSTER)
	var bytes: PackedByteArray = e.serialize()
	assert_int(bytes.size()).is_equal(base + ProductionManager.BYTES)
	assert_bool(e.deserialize(bytes)).is_true()
	assert_bool(e0.deserialize(bytes)).is_false()                                # sizes differ: refused
	var old: PackedByteArray = bytes.duplicate()
	old[0] = 1
	assert_bool(e.deserialize(old)).is_false()                                   # FORMAT 1 refused


# R0 A-184 / AI-26: the shipped `muster` is empty: params build, the manager has no muster class and issues no PRODUCE.
func test_the_shipped_muster_is_empty() -> void:
	var blk: Dictionary = _c.bot_blocks["military"]
	assert_dict(blk["muster"] as Dictionary).is_empty()
	for k: String in ["muster_period_s", "muster_reserve_ore", "muster_queue_max"]:
		assert_bool(blk.has(k)).is_true()                                        # the keys stay (10 s4.1)
	var mp: MilitaryParams = MilitaryParams.from_dict(blk, _c, HZ)
	assert_object(mp).is_not_null()
	assert_int(mp.muster_defs.size()).is_equal(0)
