class_name FleetAgentClient extends RefCounted
## The match process's side of FleetManager after the allocation ACK (04 s9.3, s9.4; NET-30): a heartbeat every
## HEARTBEAT_MS until the outcome is settled, then the result POST (a match that reached PLAYING) or the abort POST,
## retried with backoff for SPOOL_WINDOW_MS. R0 A-215: a result is in the host's spool from the tick the match ends and
## leaves it on a 2xx; this process and the FleetAgent may both deliver it, at any time, and FleetManager takes a result
## once per match id. `poll` is called once per tick, after `MatchLifecycle.tick()`; `finished` says when the process
## may exit.

enum Outcome { NONE, PENDING, DELIVERED, SPOOLED, DROPPED }

const HEARTBEAT_MS: int = 5000              ## 04 s9.2
const SPOOL_WINDOW_MS: int = 600000         ## 04 s9.4; below FleetManager's FM_ENDED_KILL_AFTER_S (900 s)
const RETRY_FIRST_MS: int = 1000            ## doubles per failure
const RETRY_MAX_MS: int = 60000
const REQUEST_TIMEOUT_MS: int = 5000
const UPLOAD_TIMEOUT_MS: int = 60000
const UPLOAD_ATTEMPTS: int = 3
const FLUSH_S: float = 2.0                  ## MATCH_END leaves before the process does
const SPECTATOR_EXTRA_S: float = 2.0        ## R0 A-207: on top of the spectator delay
const _REJECTED: PackedInt32Array = [400, 409, 413]   ## FleetManager will never take this body

var outcome: int = Outcome.NONE
var drain_requested: bool = false           ## the host is draining (the process finishes its match as usual)
var opener: Callable = FleetHttpCall.start   ## (method, url, headers, body, timeout_ms) -> FleetHttpCall
var replay: FleetReplay = FleetReplay.new()
var stats: MatchStats = MatchStats.new()

var _env: FleetEnv
var _life: MatchLifecycle
var _content: ContentSet
var _seed: int = 0
var _beat: FleetHttpCall = null
var _next_beat_ms: int = 0
var _ended_ms: int = -1
var _ticks_after: int = 0                   ## session ticks since the end, the unit of the spectator delay
var _is_result: bool = false
var _body: Dictionary = {}
var _post: FleetHttpCall = null
var _next_try_ms: int = 0
var _delay_ms: int = RETRY_FIRST_MS
var _spool_at_ms: int = 0
var _spooled: bool = false                   ## the result file has been written
var _upload: FleetHttpCall = null
var _uploads: int = 0
var _upload_at_ms: int = 0
var _uploaded: bool = false                 ## nothing left to upload


func _init(env: FleetEnv, lifecycle: MatchLifecycle, content: ContentSet, seed_value: int = 0) -> void:
	_env = env
	_life = lifecycle
	_content = content
	_seed = seed_value


func poll() -> void:
	var now: int = _life.session.now_ms()
	if _ended_ms < 0:
		_watch(now)
	else:
		_ticks_after += 1
	_heartbeat(now)
	_report(now)
	_send_replay(now)


## The outcome is delivered, spooled or given up, the last messages have had time to leave, a connected delayed
## spectator has seen the end, and the replay upload is over.
func finished() -> bool:
	return outcome >= Outcome.DELIVERED and _uploaded and linger_over()


## R0 A-207: FLUSH_S after MATCH_END, or `spectator_delay_ticks` + 2 s while a delayed spectator is connected.
func linger_over() -> bool:
	var hz: float = float(_content.rules.tick_hz)
	if _ticks_after < roundi(FLUSH_S * hz):
		return false
	for p: ServerPeer in _life.session.peers():
		if p.spectating and p.delayed != null and p.link.state < ClientLink.State.CLOSING:
			return _ticks_after >= _life.session.spectators.delay_ticks + roundi(SPECTATOR_EXTRA_S * hz)
	return true


func _watch(now: int) -> void:
	var phase: int = _life.phase
	if phase == Protocol.SessionPhase.COUNTDOWN or phase == Protocol.SessionPhase.PLAYING:
		replay.start(_life.session, _content, _life.config, _env.replay_dir,
				floori(Time.get_unix_time_from_system()), _seed)
	if phase == Protocol.SessionPhase.PLAYING:
		stats.sample(_life.session, _life.config)
	elif phase == Protocol.SessionPhase.ENDED or phase == Protocol.SessionPhase.ABORTED:
		_end(now)


func _end(now: int) -> void:
	_ended_ms = now
	_next_try_ms = now
	_spool_at_ms = now + SPOOL_WINDOW_MS
	outcome = Outcome.PENDING
	replay.finish(_life.session, _life.result_hash, _life.result.tick)
	_is_result = stats.played
	if _is_result:
		var rows: Array[Dictionary] = stats.player_rows(_life.session, _life.config, _life.result, _life.end_reason)
		_body = FleetPayloads.result(_life.config, _life.end_reason, _life.result, _life.result_hash, rows,
				replay.object_key if not _env.upload_url.is_empty() else "")   # never a name nothing will be stored under
		_spooled = _spool()                     # before the first POST: a stop from here on loses nothing
		if not _spooled:
			Log.error(&"server", "result spool is not writable (%s)" % FleetEnv.ENV_SPOOL_DIR)
	else:
		_body = FleetPayloads.abort(_life.end_reason)


func _heartbeat(now: int) -> void:
	if _beat != null:
		_beat.poll()
		if not _beat.done:
			return
		if _beat.status == 200:
			var reply: Variant = JSON.parse_string(_beat.body.get_string_from_utf8())
			if reply is Dictionary:
				var d: Dictionary = reply
				drain_requested = d.get("drain_requested", false) == true
		_beat = null
	if outcome >= Outcome.DELIVERED or now < _next_beat_ms:
		return
	_next_beat_ms = now + HEARTBEAT_MS
	_beat = _request("heartbeat", _beat_body())


func _beat_body() -> Dictionary:
	var session: ServerSession = _life.session
	var connected: PackedInt32Array = PackedInt32Array()
	for i: int in session.seat_slot.size():
		if session.seat_key[i] != 0:
			var _a: bool = connected.push_back(session.seat_slot[i])
	connected.sort()
	var bytes_out: int = 0
	for p: ServerPeer in session.peers():
		bytes_out += roundi(p.governor.rate_bps())
	var p95_ms: float = float(session.budget.percentile_us(TickBudget.TOTAL, 0.95)) / 1000.0
	return FleetPayloads.heartbeat(session.world().tick(), _life.phase, connected, p95_ms, bytes_out,
			session.feed.interest.all_ids.size())


func _request(endpoint: String, body: Dictionary) -> FleetHttpCall:
	var url: String = "%s/v1/matches/%s/%s" % [_env.url, _life.config.match_id, endpoint]
	var headers: PackedStringArray = ["Authorization: Bearer %s" % _env.token, "Content-Type: application/json"]
	return opener.call(HTTPClient.METHOD_POST, url, headers, JSON.stringify(body).to_utf8_buffer(), REQUEST_TIMEOUT_MS)


func _report(now: int) -> void:
	if outcome != Outcome.PENDING:
		return
	if _post != null:
		_post.poll()
		if _post.done:
			_answered(_post.status, now)
			_post = null
	elif now - _ended_ms >= SPOOL_WINDOW_MS and now >= _spool_at_ms:
		_give_up(now)
	elif now >= _next_try_ms:
		_post = _request("result" if _is_result else "abort", _body)


func _answered(status: int, now: int) -> void:
	if status == 200 or status == 204:
		if _is_result:
			var _e: Error = DirAccess.remove_absolute(_spool_path())
		_settle(Outcome.DELIVERED)
	elif _REJECTED.has(status):                  # the file stays: the agent sets it aside for a person to look at
		if _is_result and not _spooled:
			_spooled = _spool()
		Log.error(&"server", "FleetManager refused the %s: HTTP %d" % ["result" if _is_result else "abort", status])
		_settle(Outcome.DROPPED)
	else:
		if _is_result and not _spooled:
			_spooled = _spool()
		_next_try_ms = now + _delay_ms
		var deadline: int = _ended_ms + SPOOL_WINDOW_MS
		if now < deadline:
			_next_try_ms = mini(_next_try_ms, deadline)
		_delay_ms = mini(_delay_ms * 2, RETRY_MAX_MS)


# The window is over. An abort is dropped (FleetManager sweeps a silent match); a spooled result is left to the agent,
# and while it cannot be written the POSTs go on.
func _give_up(now: int) -> void:
	if not _is_result:
		_settle(Outcome.DROPPED)
	elif _spooled or _spool():
		_spooled = true
		Log.warn(&"server", "FleetManager unreachable: the spooled result is left to the FleetAgent")
		_settle(Outcome.SPOOLED)
	else:
		Log.error(&"server", "result spool is not writable (%s)" % FleetEnv.ENV_SPOOL_DIR)
		_spool_at_ms = now + RETRY_MAX_MS


func _spool_path() -> String:
	return _env.spool_dir.path_join("%s.json" % _life.config.match_id)


# The POST body as it is, written as `.json.tmp` and renamed once complete: a half-written file is never read.
func _spool() -> bool:
	var _d: Error = DirAccess.make_dir_recursive_absolute(_env.spool_dir)
	var target: String = _spool_path()
	var file: FileAccess = FileAccess.open(target + ".tmp", FileAccess.WRITE)
	if file == null:
		return false
	var text: String = JSON.stringify(_body)
	var written: bool = file.store_string(text)
	file.close()
	if not written or FileAccess.get_file_as_string(target + ".tmp") != text:    # a full disk can show only at the close
		return false
	return DirAccess.rename_absolute(target + ".tmp", target) == OK


func _settle(how: int) -> void:
	outcome = how
	_life.mark_reported()


# After the linger: MATCH_END and the delayed spectators come first.
func _send_replay(now: int) -> void:
	if _uploaded or outcome < Outcome.DELIVERED:
		return
	if replay.object_key.is_empty() or _env.upload_url.is_empty():
		_uploaded = true
		return
	if _upload != null:
		_upload.poll()
		if _upload.done:
			_upload_answered(_upload.status, now)
			_upload = null
	elif linger_over() and now >= _upload_at_ms:
		var headers: PackedStringArray = ["Content-Type: application/octet-stream"]
		if not _env.upload_token.is_empty():
			var _a: bool = headers.push_back("Authorization: Bearer %s" % _env.upload_token)
		_uploads += 1
		_upload = opener.call(HTTPClient.METHOD_PUT, "%s/%s" % [_env.upload_url, replay.object_key], headers,
				FileAccess.get_file_as_bytes(replay.path), UPLOAD_TIMEOUT_MS)


func _upload_answered(status: int, now: int) -> void:
	if status >= 200 and status < 300:
		_uploaded = true
		var _e: Error = DirAccess.remove_absolute(replay.path)   # 04 s13.1: gone once acknowledged
	elif _uploads >= UPLOAD_ATTEMPTS:
		_uploaded = true
		Log.error(&"server", "replay upload failed (HTTP %d): the file stays" % status)
	else:
		_upload_at_ms = now + RETRY_FIRST_MS * _uploads
