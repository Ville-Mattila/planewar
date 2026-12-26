class_name FleetReplay extends RefCounted
## The matchmade match's `.pwr` (04 s13.1; NET-30): opened as `<dir>/<match_id>.pwr` once the players are in the world,
## written by ServerSession (`replay`), finished with the result hash. `object_key` is the storage name the result
## POST carries; "" = no replay (turned off, or the file could not be opened).

var object_key: String = ""
var path: String = ""

var _writer: ReplayWriter = null
var _tried: bool = false


func start(session: ServerSession, content: ContentSet, config: MatchConfig, dir: String, unix_s: int,
		seed_value: int) -> void:
	if not config.replay or _tried:
		return
	_tried = true                               # one attempt: a full disk is not retried every tick
	var _d: Error = DirAccess.make_dir_recursive_absolute(dir)
	var writer: ReplayWriter = ReplayWriter.new()
	var target: String = dir.path_join("%s.pwr" % config.match_id)
	var err: int = writer.open_file(target, _header(session, content, config, unix_s, seed_value))
	if err != OK:
		Log.error(&"server", "replay not recorded: error %d" % err)
		return
	_writer = writer
	session.replay = writer
	path = target
	var date: Dictionary = Time.get_date_dict_from_unix_time(unix_s)
	object_key = "replays/%04d/%02d/%02d/%s.pwr" % [date["year"], date["month"], date["day"], config.match_id]


func finish(session: ServerSession, result_hash: PackedByteArray, ended_tick: int) -> void:
	if _writer == null:
		return
	var _b: PackedByteArray = _writer.finish(result_hash, ended_tick)
	if _writer.last_error != OK or not FileAccess.file_exists(path):
		Log.error(&"server", "replay not finished: error %d" % _writer.last_error)
		object_key = ""
	_writer = null
	session.replay = null


func _header(session: ServerSession, content: ContentSet, config: MatchConfig, unix_s: int,
		seed_value: int) -> ReplayHeader:
	var h: ReplayHeader = ReplayHeader.new()
	h.content_hash = session.content_hash
	h.map_hash = session.map_hash
	h.map_id = config.map_id
	h.match_id = JoinToken.uuid_bytes(config.match_id)
	h.seed_value = seed_value
	h.started_unix = unix_s
	h.tick_rate = content.rules.tick_hz
	for slot: int in session.match_slots():
		var ps: PlayerStateView = session.world().view().player_state(slot)
		var i: int = config.player_slot.find(slot)
		var user: PackedByteArray = JoinToken.uuid_bytes(config.player_user_id[i]) if i >= 0 else PackedByteArray()
		h.add_player(slot, ps.team, ps.kind, session.doctrine_index(slot), 0, user, session.slot_name[slot])
	return h
