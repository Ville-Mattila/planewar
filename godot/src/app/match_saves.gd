class_name MatchSaves extends RefCounted
## APP-04 / UX-42 (06 s8 Save/Load): the offline save slots under `dir` (three manual, the autosave; the old quick save
## is still read). Every write goes through `SafeFile` (a failure keeps the old file). `probe` says what a slot holds
## without loading it, so the Save/Load list never offers a save it cannot open (R0 A-198, A-213); `trial` builds the
## world once before a load ends the running match.

enum State { EMPTY, OK, INCOMPATIBLE, DAMAGED }

const DEFAULT_DIR: String = "user://saves"
const EXT: String = ".pws"
const AUTOSAVE: StringName = &"autosave"
const OLDER_COPY: StringName = &"ui.save.older_copy"
const QUICK: StringName = &"quick"                 ## APP-04's one save, listed only while it exists
const MANUAL: Array[StringName] = [&"slot1", &"slot2", &"slot3"]

static var dir: String = DEFAULT_DIR               ## tests use their own folder


static func path(id: StringName) -> String:
	return dir.path_join(String(id) + EXT)


static func has(id: StringName) -> bool:
	return SafeFile.exists(path(id))


## The file that holds `id`: the slot itself, or what `SafeFile` left beside it when the slot is missing or damaged.
static func file(id: StringName) -> String:
	return SafeFile.pick(path(id), whole)


## A complete save, of this build or another: the header reads and the world body matches its hash.
static func whole(bytes: PackedByteArray) -> bool:
	if bytes.size() < MatchSave.HEAD_BYTES or bytes.slice(0, MatchSave.MAGIC.size()) != MatchSave.MAGIC:
		return false
	if bytes.decode_u32(MatchSave.MAGIC.size()) != MatchSave.FORMAT:
		return true
	var s: MatchSave = MatchSave.unpack(bytes)
	if s == null:
		return false
	var head: SimSerialize.Status = SimSerialize.check(s.world_bytes)
	if head != SimSerialize.Status.OK:
		return head in MatchController.OTHER_VERSION
	return not SimSerialize.unpack(s.world_bytes).is_empty()


## Every slot the Load list shows, newest meaning first: autosave, the manual slots, the quick save when there is one.
static func ids() -> Array[StringName]:
	var out: Array[StringName] = [AUTOSAVE]
	out.append_array(MANUAL)
	if has(QUICK):
		out.append(QUICK)
	return out


static func any() -> bool:
	for id: StringName in ids():
		if has(id):
			return true
	return false


## Writes `controller`'s match into `id`; an online one is refused by its own `save_file`.
static func write(controller: MatchController, id: StringName) -> Error:
	var made: Result = Saves.try_make_dir(dir)
	return controller.save_file(path(id)) if made.ok else ERR_CANT_CREATE


## {state, map, players, tick, unix} of a slot (`reason`: its own line for a changed mission or an older copy); only `state` when the file is missing, foreign or damaged.
static func probe(id: StringName, content: ContentSet) -> Dictionary:
	var from: String = file(id)
	var out: Dictionary = probe_file(from, content)
	if out["state"] == State.OK and older_copy(from):
		out["reason"] = OLDER_COPY
	return out


## `p` is the backup of a file that is there but damaged: the save before the latest one. A missing file is not: that
## write was never reported as done.
static func older_copy(p: String) -> bool:
	return p.ends_with(SafeFile.BAK_SUFFIX) and FileAccess.file_exists(p.trim_suffix(SafeFile.BAK_SUFFIX))


static func probe_file(p: String, content: ContentSet) -> Dictionary:
	if p.is_empty() or not FileAccess.file_exists(p):
		return {"state": State.EMPTY}
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(p)
	if bytes.size() < MatchSave.HEAD_BYTES or bytes.slice(0, MatchSave.MAGIC.size()) != MatchSave.MAGIC:
		return {"state": State.DAMAGED}
	if bytes.decode_u32(MatchSave.MAGIC.size()) != MatchSave.FORMAT:
		return {"state": State.INCOMPATIBLE}
	var s: MatchSave = MatchSave.unpack(bytes)
	if s == null:
		return {"state": State.DAMAGED}
	var out: Dictionary = {"state": _world_state(s, content), "map": s.setup.map_id, "players": s.setup.slots.size(),
			"tick": s.tick, "unix": FileAccess.get_modified_time(p)}
	if out["state"] == State.INCOMPATIBLE and _mission_changed(s):
		out["reason"] = &"ui.save.mission_changed"
	return out


static func _world_state(s: MatchSave, content: ContentSet) -> State:
	var header: SimSerialize.Status = SimSerialize.check_content(s.world_bytes, content)
	if header != SimSerialize.Status.OK:
		return State.INCOMPATIBLE if header in MatchController.OTHER_VERSION else State.DAMAGED
	if SimSerialize.unpack(s.world_bytes).is_empty():   # the body fails its size or SHA-256
		return State.DAMAGED
	if not DirAccess.dir_exists_absolute(MatchWorldBuilder.map_dir(s.setup)):
		return State.INCOMPATIBLE                        # a map this build does not carry
	if not s.mission.is_empty() and _mission_of(s) == null:
		return State.INCOMPATIBLE                        # a mission this build does not carry
	return State.OK


static func _mission_changed(s: MatchSave) -> bool:
	if s.mission.is_empty():
		return false
	var found: MissionSession = MissionSession.open(StringName(str(s.mission.get("id", ""))))
	return found != null and str(s.mission.get("hash", "")) != MissionCatalog.hash_of(found.id)


static func _mission_of(s: MatchSave) -> MissionSession:
	var found: MissionSession = MissionSession.open(StringName(str(s.mission.get("id", ""))))
	if found == null or str(s.mission.get("hash", "")) != MissionCatalog.hash_of(found.id):
		return null   # not installed, or changed since this save
	return found


## The path of the most recently written slot that can be loaded, "" when there is none (the main menu's Continue).
static func newest_loadable(content: ContentSet) -> String:
	var best: String = ""
	var best_unix: int = -1
	for id: StringName in ids():
		var info: Dictionary = probe(id, content)
		var when: int = info.get("unix", -1)
		if info["state"] == State.OK and when > best_unix:
			best = file(id)
			best_unix = when
	return best


## Builds the saved world and throws it away: a load from inside a match must not end it for a file that then fails.
static func trial(id: StringName, content: ContentSet) -> State:
	var s: MatchSave = MatchSave.unpack(FileAccess.get_file_as_bytes(file(id)))
	if s == null:
		return State.DAMAGED
	var ground: Terrain = Terrain.new()
	if ground.load_map(MatchWorldBuilder.map_dir(s.setup)) != OK:
		return State.INCOMPATIBLE
	var driver: AiDriver = AiSession.make(content, ground, MatchWorldBuilder.map_dir(s.setup), Rng.new(s.setup.seed_value), s.setup.teams())
	if driver == null:
		return State.DAMAGED
	if not s.mission.is_empty():   # its bot scripts must be bound before the world deserializes (AI-34)
		var mission: MissionSession = _mission_of(s)
		if mission == null or not mission.scripts(driver):
			return State.INCOMPATIBLE
	if SimWorld.deserialize(s.world_bytes, content, driver) == null:   # AI-59: a refused AI section is another version
		return State.INCOMPATIBLE if SimSerialize.last_status in MatchController.OTHER_VERSION else State.DAMAGED
	return State.OK
