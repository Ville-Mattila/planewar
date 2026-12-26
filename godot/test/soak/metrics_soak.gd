extends Node
## NET-35 local soak: the canonical late-game scene (4 LocalTransport clients) behind a real ServerSession at the physics
## rate, with the match process's ServerTelemetry: JSON log lines on stdout and, with PW_METRICS_URL /
## PW_PROCESS_TOKEN, a metric push every 5 s. It provokes what the counters count (accepted and refused commands, a
## keyframe request, a strike, a leave), ends the match and quits.
##   "$GODOT_BIN" --headless --path godot res://test/soak/metrics_soak.tscn -- --ticks=900
## Prints SOAK_DONE with the push counts; exits 1 when the scene could not be built or a push failed.

const CLIENTS: int = 4
const PROJECTILES: int = 100
const DRAIN_TICKS: int = 45

var _canon: ServerCanon = ServerCanon.new()
var _telemetry: ServerTelemetry = ServerTelemetry.from_env()
var _ticks: int = 900
var _step: int = 0


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--ticks="):
			_ticks = arg.trim_prefix("--ticks=").to_int()
	_telemetry.server_log.match_id = "7b0f5c1e-2222-4c3d-9a10-000000000035"
	_telemetry.open()
	if not _canon.build(CLIENTS, PROJECTILES):
		get_tree().quit(1)
		return
	var replay: ReplayWriter = ReplayWriter.new()
	var _e: int = replay.open_memory(ReplayHeader.new())
	_canon.rig.session.replay = replay
	_telemetry.replay_object = "replays/7b0f5c1e.pwr"


func _physics_process(_delta: float) -> void:
	var session: ServerSession = _canon.rig.session
	_step += 1
	if _step < _ticks:
		_provoke()
		_canon.step()
	elif _step == _ticks:
		session.phase = Protocol.SessionPhase.ENDED
	_telemetry.poll(session, null, Time.get_ticks_msec())
	if _step >= _ticks + DRAIN_TICKS:
		var pushed: MetricsPusher = _telemetry.pusher
		var sent: int = 0 if pushed == null else pushed.sent
		var failed: int = 0 if pushed == null else pushed.failed
		print("SOAK_DONE ticks=%d pushes=%d failed=%d" % [_step, sent, failed])
		get_tree().quit(0 if failed == 0 else 1)


func _provoke() -> void:
	var rig: ServerRig = _canon.rig
	if _step % 30 == 0:
		var _a: int = rig.clients[0].send_command(Command.release(0))          # nothing possessed: refused
		var _b: int = rig.clients[1].send_command(Command.set_adjutant(1, true, 0, 15))
	if _step == 60:
		rig.endpoints[2].send(LocalTransport.CLIENT_CONN, Protocol.CH_CONTROL,
				PackedByteArray([Protocol.REQUEST_KEYFRAME, Protocol.KeyframeRequest.DESYNC]), true)
	if _step == 90:
		rig.endpoints[2].send(LocalTransport.CLIENT_CONN, Protocol.channel_of(Protocol.COMMAND),
				PackedByteArray([Protocol.COMMAND, 0]), true)                  # malformed: one strike
	if _step == 120:
		rig.clients[3].leave()
		rig.frozen[3] = 1
