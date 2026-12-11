extends GdUnitTestSuite
## AI-20 index of the fifteen 05 s11.2 possession edge-case scenarios SC-13..SC-27: each id names the test file and function
## that carries it; the suite fails when one is renamed or deleted, so "all listed scenarios run on every PR" cannot rot
## silently (same shape as GD-26's `test_c_index.gd`). SC-13, 14, 15, 16, 24, 26 and 27 are in `test_sc_possession.gd`; the rest
## run in their feature suites. Wall time of the six new scenarios: a few seconds (see the PR perf note); the whole set
## is well under the 90 s acceptance.

const AI: String = "res://test/sim/ai/"

# id -> [file, function]
const INDEX: Dictionary = {
	"SC-13": [AI + "test_sc_possession.gd", "test_sc13_release_resumes_saved_queue"],
	"SC-14": [AI + "test_sc_possession.gd", "test_sc14_pending_overrides_saved"],
	"SC-15": [AI + "test_sc_possession.gd", "test_sc15_pending_invalid_falls_back"],
	"SC-16": [AI + "test_sc_possession.gd", "test_sc16_possess_during_final_approach"],
	"SC-17": [AI + "test_docked_mode.gd", "test_sc17_possess_while_docked_and_launch"],
	"SC-18": [AI + "test_docked_mode.gd", "test_sc18_disconnect_while_docked"],
	"SC-19": [AI + "test_sc_bomber.gd", "test_sc19_release_mid_bomb_run_continue"],
	"SC-20": [AI + "test_sc_bomber.gd", "test_sc20_release_mid_bomb_run_reroute"],
	"SC-21": [AI + "test_sc_bomber.gd", "test_sc21_release_after_all_bombs"],
	"SC-22": [AI + "test_sc_overlays.gd", "test_sc22_handover_during_dive"],
	"SC-23": [AI + "test_sc_overlays.gd", "test_sc23_hard_ceiling_release"],
	"SC-24": [AI + "test_sc_possession.gd", "test_sc24_double_possess_same_tick"],
	"SC-25": [AI + "test_sc_overlays.gd", "test_sc25_input_starvation_bridge"],
	"SC-26": [AI + "test_sc_possession.gd", "test_sc26_last_command_wins_echo"],
	"SC-27": [AI + "test_sc_possession.gd", "test_sc27_bot_respects_human_lock"],
}


func test_all_fifteen_scenario_ids_are_indexed() -> void:
	assert_int(INDEX.size()).is_equal(15)
	for k: int in range(13, 28):
		assert_bool(INDEX.has("SC-%02d" % k)).override_failure_message("SC-%02d missing from the index" % k).is_true()


func test_every_indexed_test_still_exists() -> void:
	for id: String in INDEX:
		var pair: Array = INDEX[id]
		var text: String = FileAccess.get_file_as_string(pair[0])
		assert_bool(not text.is_empty()).override_failure_message("%s: %s is missing" % [id, pair[0]]).is_true()
		assert_bool(text.contains("func %s(" % pair[1])).override_failure_message("%s: %s no longer holds %s" % [id, pair[0], pair[1]]).is_true()
