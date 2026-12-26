extends GdUnitTestSuite
## UX-42: a recorded match behind `ReplayMatchController`: the same world as the live one, play, speed, seek, no commands.

const LENGTH: int = 900

var _rig: AppReplayRig
var _scale: float = 1.0


func before() -> void:
	_scale = Engine.time_scale
	_rig = AppReplayRig.new()
	_rig.record(self, LENGTH)
	_rig.free_match()
	await get_tree().process_frame


func after() -> void:
	var _r: Error = DirAccess.remove_absolute(AppReplayRig.PATH)
	Engine.time_scale = _scale
	App.offline_match = false


func _open() -> ReplayMatchController:
	var r: ReplayMatchController = auto_free(ReplayMatchController.new()) as ReplayMatchController
	add_child(r)
	r.set_process(false)
	var res: Result = r.open_replay(AppReplayRig.PATH, _rig.content)
	assert_bool(res.ok).override_failure_message(res.message).is_true()
	return r


func _run_to(r: ReplayMatchController, tick: int) -> void:
	for _i: int in LENGTH * 3:
		if r.playhead >= float(tick):
			return
		r.tick_once()


## Every ship alive live at `tick` is in the viewer within the wire's quantisation.
func _assert_world(r: ReplayMatchController, tick: int) -> void:
	var live: Dictionary = _rig.ships[tick]
	var v: SimView = r.view()
	assert_int(v.ships().size()).is_equal(live.size())
	for id: int in live:
		var at: Vector3 = live[id]
		assert_float(v.pos(id).distance_to(at)).override_failure_message("ship %d at %d" % [id, tick]).is_less(1.0)


func test_it_plays_the_recorded_world_and_takes_no_command() -> void:
	var r: ReplayMatchController = _open()
	assert_bool(r.is_running()).is_true()
	assert_bool(r.spectating).is_true()
	assert_int(r.local_slot()).is_equal(Protocol.SLOT_SPECTATOR)
	assert_str(String(r.setup.map_id)).is_equal("tiny_test")
	assert_str(r.names[0]).is_equal("Pilot 0")
	assert_int(r.submit(Command.possess(0, _rig.possessed)).code).is_equal(CommandResult.Code.REJECTED_NO_RIGHTS)
	assert_array(Array(r.view().structures())).is_not_empty()
	for t: int in [300, 700]:
		_run_to(r, t)
		r._sample()
		_assert_world(r, t)
	assert_int(r.view().possessor(_rig.possessed)).is_equal(0)
	assert_int(r.view().player_state(0).possessed).is_equal(_rig.possessed)


func test_every_team_is_visible_to_the_viewer() -> void:
	var r: ReplayMatchController = _open()
	var teams: Dictionary = {}
	for id: int in r.view().visible_ids(0):
		teams[r.view().team(id)] = true
		assert_bool(r.view().visible_to(0, id)).is_true()
	assert_bool(teams.has(0) and teams.has(1)).is_true()


func test_seek_forward_and_back_lands_on_the_recorded_world_with_possession() -> void:
	var r: ReplayMatchController = _open()
	for t: int in [700, 100, 500]:
		r.seek_to(float(t))
		assert_float(r.playhead).is_equal(float(t))
		_assert_world(r, t)
		assert_int(r.view().possessor(_rig.possessed)).is_equal(0 if t > 30 else -1)
	r.seek_to(-500.0)
	assert_float(r.position_s()).is_equal(0.0)
	r.seek_to(1.0e9)
	assert_bool(r.at_end()).is_true()


func test_pause_speed_and_the_end() -> void:
	var r: ReplayMatchController = _open()
	var at: float = r.playhead
	r.tick_once()
	assert_float(r.playhead).is_equal(at + 1.0)
	r.toggle_play()
	r.tick_once()
	assert_float(r.playhead).is_equal(at + 1.0)
	r.toggle_play()
	r.cycle_speed(1)
	assert_float(r.speed).is_equal(2.0)
	r.tick_once()
	assert_float(r.playhead).is_equal(at + 3.0)
	r.cycle_speed(-1)
	assert_float(r.speed).is_equal(1.0)
	r.set_paused(true)
	r.advance(1.0)
	assert_float(r.playhead).is_equal(at + 3.0)
	r.set_paused(false)
	r.seek_to(1.0e9)
	r.toggle_play()                 # play at the end starts over
	assert_float(r.position_s()).is_equal(0.0)
	assert_bool(r.playing).is_true()
	assert_float(r.length_s()).is_equal_approx(float(LENGTH - 1) / 30.0, 0.2)


func test_a_damaged_and_a_foreign_replay_are_refused_without_a_crash() -> void:
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(AppReplayRig.PATH)
	var path: String = "user://test_replay_viewer_bad.pwr"
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	var _w: bool = f.store_string("junk")
	f.close()
	var r: ReplayMatchController = auto_free(ReplayMatchController.new()) as ReplayMatchController
	add_child(r)
	assert_int(r.open_replay(path, _rig.content).error).is_equal(ERR_FILE_CORRUPT)
	f = FileAccess.open(path, FileAccess.WRITE)
	_w = f.store_buffer(bytes)
	f.close()
	var keep: PackedByteArray = _rig.content.content_hash
	var changed: PackedByteArray = keep.duplicate()
	changed[0] = changed[0] ^ 1
	_rig.content.content_hash = changed
	var res: Result = r.open_replay(path, _rig.content)
	_rig.content.content_hash = keep
	assert_int(res.error).is_equal(ERR_FILE_UNRECOGNIZED)
	var _r: Error = DirAccess.remove_absolute(path)
