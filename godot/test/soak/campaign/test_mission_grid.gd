extends GdUnitTestSuite
## GD-30, nightly: the 02 s16.2 missions are not tuned to one run. Each is won with five seeds, at three start times
## (0, 1 and 10 s after the start) and by a clumsy player: 0.2 s late on the trigger and bomb release, 5 s of reading
## before each beat, 1.5 s to pick up each new target and one ship lost on the way. The nightly job runs the cross (every
## seed at the start, every start time on the first seed) to stay inside its time limit; MISSION_GRID=full runs all of
## the 5 x 3 grid, about half an hour.

const SEEDS: Array[int] = [1, 2, 3, 4, 5]
const OFFSETS_S: Array[float] = [0.0, 1.0, 10.0]
const FLAK_SEEDS: Array[int] = [1, 2, 3, 4, 11, 42]
const FLAK_BY_S: float = 600.0          ## R0 B.45 A-221: the second Bomber, from the Flak Battery alone
const CLUMSY_CRASH: Dictionary = {"m01_landfall": &"uplink", "m02_two_kill_speeds": &"beacons", "m03_hands_off": &"hunt"}


func test_m1_is_won_on_every_seed_and_start_time(timeout := 1800000) -> void:
	_grid("m01_landfall")


func test_m2_is_won_on_every_seed_and_start_time(timeout := 1800000) -> void:
	_grid("m02_two_kill_speeds")


func test_m3_is_won_on_every_seed_and_start_time(timeout := 1800000) -> void:
	_grid("m03_hands_off")


func test_m3_second_bomber_falls_to_the_flak_on_every_seed(timeout := 1800000) -> void:
	for seed_no: int in FLAK_SEEDS:
		var r: MissionRun = MissionRun.new()
		assert_str(r.start("m03_hands_off", PackedStringArray(), seed_no)).is_equal("")
		var failed: String = MissionPlays.new(r).play("m03_hands_off")
		var at_s: float = r.objective(&"o_bomber_2").done_at_s
		print("FLAK seed=%d second bomber at %.0f s, mission %.0f s %s" % [seed_no, at_s, r.seconds(), failed])
		assert_str(failed).is_equal("")
		assert_float(at_s).is_between(0.0, FLAK_BY_S)


func _grid(id: String) -> void:
	var lost: PackedStringArray = PackedStringArray()
	var full: bool = OS.get_environment("MISSION_GRID") == "full"
	for seed_no: int in SEEDS:
		for offset: float in OFFSETS_S:
			if full or offset == 0.0 or seed_no == SEEDS[0]:
				var _a: bool = _run(id, seed_no, offset, false, lost)
	for seed_no: int in [1, 2]:
		var _b: bool = _run(id, seed_no, 0.0, true, lost)
	assert_array(Array(lost)).is_empty()


func _run(id: String, seed_no: int, offset: float, clumsy: bool, lost: PackedStringArray) -> bool:
	var began: int = Time.get_ticks_msec()
	var r: MissionRun = MissionRun.new()
	r.debug = clumsy
	if clumsy:
		r.lag_ticks = 6
		r.pause_s = 5.0
		r.crash_at = CLUMSY_CRASH[id]
	var failed: String = r.start(id, PackedStringArray(), seed_no)
	if failed == "":
		r.idle(offset)
		failed = MissionPlays.new(r).play(id)
	var line: String = "GRID %s seed=%d offset=%.0f clumsy=%d t=%.0f hits=%d wall=%d %s" % [id, seed_no, offset, int(clumsy), r.seconds(),
			r.ground_hits, floori((Time.get_ticks_msec() - began) / 1000.0), "WON" if failed == "" else "LOST at " + failed + " " + String(r.rt.lost_by())]
	print(line)
	if failed != "" or (not clumsy and id == "m01_landfall" and r.ground_hits > 0):
		var _a: bool = lost.push_back(line)
	return failed == ""
