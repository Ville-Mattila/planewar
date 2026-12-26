class_name ServerTelemetry extends RefCounted
## What ServerMain holds of the observability of a match process (NET-35): the JSON log, the metric push to the
## FleetAgent every PUSH_MS and the summary line. `poll` once per tick, after the session's.

const ENV_URL: String = "PW_METRICS_URL"           ## set by the FleetAgent; absent = no push
const ENV_TOKEN: String = "PW_PROCESS_TOKEN"
const PUSH_MS: int = 5000                          ## 04 s14

var server_log: ServerLog = ServerLog.new()
var metrics: MatchMetrics = MatchMetrics.new()
var pusher: MetricsPusher = null
var replay_object: String = ""                     ## the replay's storage key, set by whoever records it
var _next_ms: int = 0
var _collecting: bool = false
var _phase: int = -1                               ## the session phase last seen


func _init(url: String = "", token: String = "") -> void:
	if url.is_empty():
		return
	pusher = MetricsPusher.new(url, token)


static func from_env() -> ServerTelemetry:
	return ServerTelemetry.new(OS.get_environment(ENV_URL), OS.get_environment(ENV_TOKEN))


## Installs the JSON log; a push URL that cannot be used is logged and dropped.
func open() -> void:
	server_log.install()
	if pusher != null and not pusher.error.is_empty():
		Log.error(&"server", pusher.error)
		pusher = null


## `lifecycle` may be null (a bare session). `now_ms` is wall time, for the push interval.
func poll(session: ServerSession, lifecycle: MatchLifecycle, now_ms: int) -> void:
	server_log.session = session
	if lifecycle != null and lifecycle.config != null:
		server_log.match_id = lifecycle.config.match_id
	if session.phase != _phase:
		_on_phase(session, lifecycle)
	if pusher == null:
		return
	pusher.poll(now_ms)
	if not _collecting and now_ms >= _next_ms:
		_collecting = true
		_next_ms = now_ms + PUSH_MS
	if _collecting:
		var samples: Array[Array] = metrics.step(session, now_ms)
		if not samples.is_empty():
			_collecting = false
			pusher.push(body(samples), now_ms)


func body(samples: Array[Array]) -> PackedByteArray:
	return JSON.stringify({"match_id": server_log.match_id, "samples": samples}).to_utf8_buffer()


func _on_phase(session: ServerSession, lifecycle: MatchLifecycle) -> void:
	var was: int = _phase
	_phase = session.phase
	if _phase == Protocol.SessionPhase.PLAYING:
		ServerLog.event(Log.Level.INFO, &"match_started", {"clients": session.peers().size()})
	elif _phase >= Protocol.SessionPhase.ENDED and was < Protocol.SessionPhase.ENDED:
		var reason: int = lifecycle.end_reason if lifecycle != null else session.world().judge().end_reason()
		ServerLog.event(Log.Level.INFO, &"match_summary", MatchSummary.fields(session, _phase, reason, replay_object))
