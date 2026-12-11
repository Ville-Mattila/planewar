extends GdUnitTestSuite
## C-06 (02 s18.3, R0 B.25 A-128, GD-26): the real BomberBrain ATTACK on a Refinery guarded by one, then two finished,
## powered and supplied flak_battery towers, the Bomber 600 m over them, 50 fixed seeds each (`C06Rig`). The preconditions
## are asserted first: a failure there is a BUG for the owning lane, not a C-06 result. The band is read from
## `c06_bomber_vs_flak.json`: the 02 band (>= 60 % survive with one, >= 80 % die before release with two), met with the
## Bomber held on its run (R0 B.37 A-174, GD-59); a half that misses falls back to the measured rate minus 10 points (A-128).

const FILE: String = "res://test/sim/balance/c06_bomber_vs_flak.json"

var _cfg: Dictionary = {}
var _one: Dictionary = {}
var _two: Dictionary = {}


func before() -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(FILE))
	_cfg = parsed as Dictionary
	var seeds: int = int(_cfg["seeds"])
	var rel: float = float(_cfg["bomber_rel_m"])
	_one = C06Rig.sweep(1, seeds, rel)
	_two = C06Rig.sweep(2, seeds, rel)
	for leg: Dictionary in [_one, _two]:   # GD-59: the held legs' split, shells and hp01, printed for the PR
		var hp: String = "%.2f..%.2f" % [leg["hp_rel_lo"], leg["hp_rel_hi"]] if int(leg["released"]) > 0 else "n/a"
		print("C-06 held %s Flak: released %d, killed inbound %d, after abort %d, neither %d; aborted %d; shells %d..%d; hp01 at release %s" % [
			"one" if leg == _one else "two", leg["released"], leg["killed_inbound"], leg["killed_after_abort"], leg["neither"],
			leg["aborted"], leg["shells_lo"], leg["shells_hi"], hp])


func _pct(n: int) -> float:
	return 100.0 * float(n) / float(int(_cfg["seeds"]))


func test_c06_preconditions_hold_for_every_seed() -> void:
	var msgs: PackedStringArray = PackedStringArray()
	msgs.append_array(_one["pre_fail"] as PackedStringArray)
	msgs.append_array(_two["pre_fail"] as PackedStringArray)
	assert_array(Array(msgs)).override_failure_message("A-128 precondition failure (file a BUG task, not a C-06 result): %s" % "; ".join(msgs.slice(0, 6))).is_empty()


func test_c06_one_flak_the_bomber_survives_to_release_at_least_the_floor() -> void:
	var rate: float = _pct(int(_one["released"]))
	assert_float(rate).override_failure_message("C-06 one Flak: %.0f %% released (floor %s, band %s)" % [rate, _cfg["one_flak_survive_min"], _cfg["band"]["one_flak_survive_min"]]).is_greater_equal(float(_cfg["one_flak_survive_min"]))


func test_c06_two_flak_the_bomber_dies_before_release_at_least_the_floor() -> void:
	var rate: float = _pct(int(_two["died"]))                                  # a run stops at the first bomb: died = before release
	assert_float(rate).override_failure_message("C-06 two Flak: %.0f %% died before release (floor %s, band %s)" % [rate, _cfg["two_flak_die_min"], _cfg["band"]["two_flak_die_min"]]).is_greater_equal(float(_cfg["two_flak_die_min"]))


func test_c06_the_floors_never_exceed_the_02_band_and_the_measured_rates_clear_them() -> void:
	var band: Dictionary = _cfg["band"]
	assert_float(float(_cfg["one_flak_survive_min"])).is_less_equal(float(band["one_flak_survive_min"]))
	assert_float(float(_cfg["two_flak_die_min"])).is_less_equal(float(band["two_flak_die_min"]))
	assert_float(float(_cfg["measured"]["one_flak_survive_pct"])).is_greater_equal(float(_cfg["one_flak_survive_min"]))
	assert_float(float(_cfg["measured"]["two_flak_die_pct"])).is_greater_equal(float(_cfg["two_flak_die_min"]))


func test_c06_the_recorded_measurement_is_what_the_sweep_measures() -> void:
	assert_float(_pct(int(_one["released"]))).is_equal_approx(float(_cfg["measured"]["one_flak_survive_pct"]), 0.5)
	assert_float(_pct(int(_two["died"]))).is_equal_approx(float(_cfg["measured"]["two_flak_die_pct"]), 0.5)


## A-174: the held legs never abort and every run starts in RUN_IN (R2), so the 600 m legs measure Flak lethality.
func test_c06_held_legs_never_abort_and_start_in_the_run_in() -> void:
	for r: Dictionary in [_one, _two]:
		assert_int(int(r["aborted"])).is_equal(0)
		assert_int(int(r["start_run_in"])).is_equal(int(_cfg["seeds"]))


## A-174 control: bands pinned, hull rules as shipped (PR #244's split): every run aborts in R2 with hp01 below
## attack_run.abort_hp01 and none releases; pinned under `measured.shipped_hull_rules`.
func test_c06_control_shipped_hull_rules_abort_in_r2_and_never_release() -> void:
	var pin: Dictionary = _cfg["measured"]["shipped_hull_rules"]
	var abort_hp: float = float(Ai14Kit.ap(&"bomber")["attack_run"]["abort_hp01"])
	var n: int = int(pin["seeds"])
	for n_flak: int in [1, 2]:
		var r: Dictionary = C06Rig.sweep(n_flak, n, float(_cfg["bomber_rel_m"]), false)
		var what: String = "%d Flak: %s" % [n_flak, str(r)]
		assert_int(int(r["aborted"])).override_failure_message(what).is_equal(n)
		assert_int(int(r["abort_in_r2"])).override_failure_message(what).is_equal(n)
		assert_int(int(r["start_run_in"])).override_failure_message(what).is_equal(n)
		assert_float(float(r["hp_abort_hi"])).override_failure_message(what).is_less(abort_hp)
		assert_int(int(r["released"])).override_failure_message(what).is_equal(0)
		assert_int(int(r["killed_inbound"])).override_failure_message(what).is_equal(int(pin["inbound_deaths_%d_flak" % n_flak]))
		assert_array(Array(r["pre_fail"] as PackedStringArray)).override_failure_message(what).is_empty()


func test_c06_control_without_a_flak_every_bomber_releases() -> void:
	var r: Dictionary = C06Rig.sweep(0, 8, float(_cfg["bomber_rel_m"]))
	assert_int(int(r["released"])).is_equal(8)
	assert_int(int(r["died"])).is_equal(0)
	assert_int(int(r["aborted"])).is_equal(0)
	assert_array(Array(r["pre_fail"] as PackedStringArray)).is_empty()


func test_c06_a_second_flak_never_helps_the_bomber() -> void:
	assert_int(int(_two["released"])).is_less_equal(int(_one["released"]))


func test_c06_one_seed_is_deterministic() -> void:
	var a: C06Rig = C06Rig.new()
	a.build(7, 1, float(_cfg["bomber_rel_m"]))
	a.run()
	var b: C06Rig = C06Rig.new()
	b.build(7, 1, float(_cfg["bomber_rel_m"]))
	b.run()
	assert_int(a.death_tick).is_equal(b.death_tick)
	assert_int(a.release_tick).is_equal(b.release_tick)
	assert_bool(a.w.serialize() == b.w.serialize()).is_true()


func test_c06_the_forced_600_m_setup_holds_over_the_flak() -> void:
	var r: C06Rig = C06Rig.new()
	r.build(3, 1, float(_cfg["bomber_rel_m"]))
	r.run()
	var tol: float = C06Rig.rel_tol_m()
	assert_float(tol).override_failure_message("tolerance = vz_max_mps / kp_alt of the Bomber's guidance block").is_greater(0.0)
	assert_float(r.rel_min_in_range).is_greater_equal(float(_cfg["bomber_rel_m"]) - tol)
	assert_float(r.rel_max_in_range).is_less_equal(float(_cfg["bomber_rel_m"]) + tol)
	assert_array(Array(r.run_preconditions())).is_empty()


func _flak_floor_m() -> float:
	for sd: StructureDef in Ai17Kit.content().structures:
		if sd.id == &"flak_battery":
			return float(sd.tower["h_rel_min"])
	return 0.0


## C-06c (R0 B.27 A-138): the control leg on the SHIPPED bands (`bomber_rel_m` overrides the brain's bands for the C-06
## legs only). Once a Flak covers the target the brain flies the DECK band: R2 ends in DECK, the Bomber crosses the Flak's
## range during R2 at or below `h_rel_min` (it enters range_m still settling to the deck: two ticks of the altitude law's
## climb cap of slack) and releases below it, the Flak fires no shell, the stick is released, and the defenders first see it at the Deck
## horizon (02 s10.3, not a precondition failure). This is designed counterplay; the numbers are pinned under
## `measured.shipped_bands`.
func test_c06c_control_shipped_bands_dive_to_the_deck_under_the_flak_floor() -> void:
	var pin: Dictionary = _cfg["measured"]["shipped_bands"]
	var rel_hi: float = -INF
	var seen_lo: float = INF
	var seen_hi: float = -INF
	for sd: int in range(1, int(pin["seeds"]) + 1):
		var r: C06Rig = C06Rig.new()
		r.build(sd, 1, 0.0)
		r.run()
		var what: String = "seed %d: band at R2 %d, rel %.0f, shells %d, released %s" % [sd, r.band_at_r2, r.rel_max_r2, r.flak_shells, r.released()]
		assert_int(r.band_at_r2).override_failure_message(what).is_equal(AttackRun.Band.DECK)
		assert_float(r.rel_max_r2).override_failure_message(what).is_less_equal(_flak_floor_m() + C06Rig.descent_slack_m())
		assert_float(r.rel_at_release).override_failure_message(what).is_less(_flak_floor_m())
		assert_int(r.flak_shells).override_failure_message(what).is_equal(0)
		assert_bool(r.released()).override_failure_message(what).is_true()
		rel_hi = maxf(rel_hi, r.rel_max_r2)
		seen_lo = minf(seen_lo, r.first_seen_m)
		seen_hi = maxf(seen_hi, r.first_seen_m)
	assert_float(rel_hi).is_less_equal(float(pin["rel_in_range_max_m"]))
	assert_float(seen_lo).is_greater_equal(float(pin["seen_min_m"]))
	assert_float(seen_hi).is_less_equal(float(pin["seen_max_m"]))


## GD-58 (AI-53 F3): the split of each leg; GD-34 must not tune Flak data against deaths after an abort. The floors stay
## on the sum. GD-59 (the Bomber held on its run): one Flak 50 / 0 / 0 / 0, two Flak 0 / 50 / 0 / 0.
func _split(r: Dictionary) -> Dictionary:
	return {"released": int(r["released"]), "killed_inbound": int(r["killed_inbound"]), "killed_after_abort": int(r["killed_after_abort"])}


func test_c06_the_split_adds_up_and_is_what_the_json_records() -> void:
	for leg: String in ["one_flak", "two_flak"]:
		var r: Dictionary = _one if leg == "one_flak" else _two
		var rec: Dictionary = _cfg["measured"][leg + "_split"]
		assert_int(int(r["killed_inbound"]) + int(r["killed_after_abort"])).is_equal(int(r["died"]))
		var want: Dictionary = {"released": int(rec["released"]), "killed_inbound": int(rec["killed_inbound"]), "killed_after_abort": int(rec["killed_after_abort"])}
		assert_dict(_split(r)).override_failure_message("%s split drifted from the JSON: %s" % [leg, _split(r)]).is_equal(want)
		assert_int(int(r["neither"])).is_equal(int(rec["neither"]))
		assert_int(int(rec["released"]) + int(rec["killed_inbound"]) + int(rec["killed_after_abort"]) + int(rec["neither"])).is_equal(int(_cfg["seeds"]))


## GD-59: shells spent and hp01 at release are pinned by the JSON (read from the same sweeps). The hp01 tolerance is half
## a hit: flak_gun's damage over the Bomber's hp.
func test_c06_held_legs_shells_and_hp01_at_release_are_what_the_json_records() -> void:
	var m: Dictionary = _cfg["measured"]
	assert_int(int(_one["shells_lo"])).is_equal(int(m["one_flak_shells"]))
	assert_int(int(_one["shells_hi"])).is_equal(int(m["one_flak_shells"]))
	assert_int(int(_two["shells_lo"])).is_equal(int(m["two_flak_shells"]))
	assert_int(int(_two["shells_hi"])).is_equal(int(m["two_flak_shells"]))
	var dmg: float = 0.0
	for wd: WeaponDef in Ai17Kit.content().weapons:
		if wd.id == &"flak_gun":
			dmg = float(wd.damage_max)
	var tol: float = 0.5 * dmg / float(Ai14Kit.ship(&"bomber").hp)
	assert_float(float(_one["hp_rel_lo"])).is_equal_approx(float(m["one_flak_hp01_at_release"]), tol)
	assert_float(float(_one["hp_rel_hi"])).is_equal_approx(float(m["one_flak_hp01_at_release"]), tol)


func test_c06_the_floor_stays_on_the_sum_of_both_kinds_of_death() -> void:
	var rec: Dictionary = _cfg["measured"]["two_flak_split"]
	var pct: float = _pct(int(rec["killed_inbound"]) + int(rec["killed_after_abort"]))
	assert_float(pct).is_equal_approx(float(_cfg["measured"]["two_flak_die_pct"]), 0.5)
