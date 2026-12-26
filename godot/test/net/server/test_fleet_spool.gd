extends GdUnitTestSuite
## NET-30 (R0 A-215): the result file. It is complete in the tick the match ends, so a process that dies from then on
## loses nothing; it stays after a refusal; while it cannot be written the POSTs go on. The match harness is
## test_fleet_agent_client.gd's.

const Client: GDScript = preload("res://test/net/server/test_fleet_agent_client.gd")


func before_test() -> void:
	var keys: Dictionary = JoinTokenKit.doc()["keys"]
	OS.set_environment(JoinKeys.ENV_CURRENT, str(keys["current"]))
	Client._wipe(Client.ROOT)


func after_test() -> void:
	OS.unset_environment(JoinKeys.ENV_CURRENT)
	Client._wipe(Client.ROOT)


func test_a_refused_result_is_not_retried_and_stays_spooled() -> void:
	for status: int in [400, 409, 413]:
		Client._wipe(Client.ROOT)
		_refused(status)


func _refused(status: int) -> void:
	var m: Client.Match = Client._playing()
	m.fleet.result_status = status
	assert_bool(m.until(Protocol.SessionPhase.REPORTED)).is_true()
	m.wait_s(700)
	assert_int(m.client.outcome).is_equal(FleetAgentClient.Outcome.DROPPED)
	assert_int(m.fleet.sent("result").size()).is_equal(1)
	assert_bool(FileAccess.file_exists(Client._spool_file(m))).is_true()
	assert_bool(m.client.finished()).is_true()


## A-215: the file is complete in the tick the match ends; a process that dies from then on loses nothing.
func test_a_stop_right_after_the_end_leaves_the_complete_result_in_the_spool() -> void:
	for down: bool in [false, true]:
		Client._wipe(Client.ROOT)
		var m: Client.Match = Client._playing()
		m.fleet.down = down
		m.fleet.hold = "/result"
		assert_bool(m.until(Protocol.SessionPhase.ENDED)).is_true()      # the client has polled this tick, no more
		_assert_the_agent_can_deliver(m)


func test_a_stop_during_the_retries_loses_nothing() -> void:
	var m: Client.Match = Client._playing()
	m.fleet.down = true
	assert_bool(m.until(Protocol.SessionPhase.ENDED)).is_true()
	m.wait_s(30)
	assert_int(m.fleet.sent("result").size()).is_greater(3)
	_assert_the_agent_can_deliver(m)


func test_a_stop_between_the_200_and_the_delete_stores_one_result() -> void:
	var m: Client.Match = Client._playing()
	m.fleet.hold = "/result"                                        # FleetManager has it; the answer is not read
	assert_bool(m.until(Protocol.SessionPhase.ENDED)).is_true()
	assert_int(m.fleet.forwards).is_equal(1)
	_assert_the_agent_can_deliver(m)
	assert_int(m.fleet.forwards).is_equal(1)


# The process is gone (never polled again): the agent reads the file and posts it.
func _assert_the_agent_can_deliver(m: Client.Match) -> void:
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(Client._spool_file(m)))
	assert_bool(doc is Dictionary).override_failure_message("no complete result file").is_true()
	if not doc is Dictionary:
		return
	var body: Dictionary = doc
	assert_str(str(body["result_hash"])).is_equal(m.run.life.result_hash.hex_encode())
	assert_bool(FileAccess.file_exists(Client._spool_file(m) + ".tmp")).is_false()
	m.fleet.post_result(m.run.config.match_id, body)
	assert_int(m.fleet.forwards).is_equal(1)


func test_an_unwritable_spool_keeps_the_posts_going_past_the_window() -> void:
	var _d: Error = DirAccess.make_dir_recursive_absolute(Client.ROOT)
	var blocker: FileAccess = FileAccess.open(Client.ROOT + "/spool", FileAccess.WRITE)   # a file where the folder goes
	blocker.close()
	var m: Client.Match = Client._playing()
	m.fleet.down = true
	assert_bool(m.until(Protocol.SessionPhase.ENDED)).is_true()
	m.wait_s(700)
	assert_int(m.client.outcome).is_equal(FleetAgentClient.Outcome.PENDING)
	var tries: int = m.fleet.sent("result").size()
	m.wait_s(130)
	assert_int(m.fleet.sent("result").size()).is_greater(tries)
	m.fleet.down = false
	m.wait_s(130)
	assert_int(m.client.outcome).is_equal(FleetAgentClient.Outcome.DELIVERED)


func test_a_spool_that_becomes_writable_is_written_at_the_next_failure() -> void:
	var _d: Error = DirAccess.make_dir_recursive_absolute(Client.ROOT)
	var blocker: FileAccess = FileAccess.open(Client.ROOT + "/spool", FileAccess.WRITE)
	blocker.close()
	var m: Client.Match = Client._playing()
	m.fleet.down = true
	assert_bool(m.until(Protocol.SessionPhase.ENDED)).is_true()
	var _r: Error = DirAccess.remove_absolute(Client.ROOT + "/spool")
	m.wait_s(5)
	assert_bool(FileAccess.file_exists(Client._spool_file(m))).is_true()


func test_a_refusal_writes_the_spool_that_could_not_be_written_at_the_end() -> void:
	var _d: Error = DirAccess.make_dir_recursive_absolute(Client.ROOT)
	var blocker: FileAccess = FileAccess.open(Client.ROOT + "/spool", FileAccess.WRITE)
	blocker.close()
	var m: Client.Match = Client._playing()
	m.fleet.result_status = 409
	assert_bool(m.until(Protocol.SessionPhase.ENDED)).is_true()     # posted, the answer not yet read
	var _r: Error = DirAccess.remove_absolute(Client.ROOT + "/spool")
	m.wait_s(1)
	assert_int(m.client.outcome).is_equal(FleetAgentClient.Outcome.DROPPED)
	assert_bool(FileAccess.file_exists(Client._spool_file(m))).is_true()
