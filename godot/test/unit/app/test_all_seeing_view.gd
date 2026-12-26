extends GdUnitTestSuite
## UX-42: `AllSeeingView` delegates every `SimView` method and only lifts the fog.


func test_every_sim_view_method_is_delegated() -> void:
	var declared: PackedStringArray = PackedStringArray()
	for m: Dictionary in (load("res://src/sim/sim_view.gd") as Script).get_script_method_list():
		var _a: bool = declared.append(str(m["name"]))
	var mine: PackedStringArray = PackedStringArray()
	for m: Dictionary in (load("res://src/app/all_seeing_view.gd") as Script).get_script_method_list():
		var _b: bool = mine.append(str(m["name"]))
	var source: String = FileAccess.get_file_as_string("res://src/app/all_seeing_view.gd")
	for name: String in declared:
		if name != "_init" and not name.begins_with("@"):
			assert_bool(source.contains("\nfunc %s(" % name)).override_failure_message("not delegated: " + name).is_true()
	assert_array(Array(mine)).is_not_empty()


func test_both_teams_show_and_each_entity_once() -> void:
	var rig: AppReplayRig = AppReplayRig.new()
	rig.record(self, 30)
	var v: SimView = rig.mc.view()
	var all: AllSeeingView = AllSeeingView.new(v)
	var ids: PackedInt32Array = all.visible_ids(0)
	var seen: Dictionary = {}
	var teams: Dictionary = {}
	for id: int in ids:
		assert_bool(seen.has(id)).is_false()
		seen[id] = true
		teams[all.team(id)] = true
		assert_bool(all.visible_to(0, id)).is_true()
		assert_vector(all.pos(id)).is_equal(v.pos(id))
	assert_bool(teams.has(0) and teams.has(1)).is_true()
	assert_int(ids.size()).is_greater(v.visible_ids(0).size() - 1)
	for id: int in v.ships():
		assert_bool(seen.has(id)).is_true()
	rig.free_match()
	App.offline_match = false
	var _r: Error = DirAccess.remove_absolute(AppReplayRig.PATH)
