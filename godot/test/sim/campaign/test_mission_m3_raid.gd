extends GdUnitTestSuite
## GD-30: the M3 raid does not run out. However late the player takes the Autocannon, raiders are within its reach, and
## the raid goal is still met from the turret.

const WITHIN_S: float = 300.0             ## from taking the turret to the third kill


func test_the_raid_is_won_from_a_turret_taken_at_once(timeout := 600000) -> void:
	_raid_at(30.0)


func test_the_raid_is_won_from_a_turret_taken_after_ten_minutes(timeout := 600000) -> void:
	_raid_at(630.0)


func test_the_raid_is_won_from_a_turret_taken_after_twenty_five_minutes(timeout := 900000) -> void:
	_raid_at(1500.0)


func _raid_at(at_s: float) -> void:
	var r: MissionRun = MissionRun.new()
	assert_str(r.start("m03_hands_off")).is_equal("")
	var plays: MissionPlays = MissionPlays.new(r)
	plays.turret_at_s = at_s
	assert_str(plays.raid()).is_equal("")
	print("m3 raid from ", at_s, " s won at ", r.objective(&"o_raiders").done_at_s)
	assert_float(r.objective(&"o_raiders").done_at_s).is_between(at_s, at_s + WITHIN_S)
	assert_bool(r.running()).is_true()
