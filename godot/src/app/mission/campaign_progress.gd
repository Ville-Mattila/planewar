class_name CampaignProgress extends RefCounted
## APP-03 (02 s16.2): which missions are complete and their best medal, `user://campaign.cfg`. Missions unlock in order
## from this. Blocked storage (web private mode) keeps nothing past the session.

const DEFAULT_PATH: String = "user://campaign.cfg"
const SECTION: String = "medals"
const RANK: Array[String] = ["bronze", "silver", "gold"]

static var path: String = DEFAULT_PATH   ## test seam


static func is_complete(stem: StringName) -> bool:
	return medal_of(stem) != &""


## The best medal of `stem`, &"" while not completed.
static func medal_of(stem: StringName) -> StringName:
	return StringName(str(_load().get_value(SECTION, String(stem), "")))


## Keeps the better of the stored medal and `medal`.
static func record(stem: StringName, medal: StringName) -> Error:
	if stem == &"" or RANK.find(String(medal)) <= RANK.find(String(medal_of(stem))):
		return OK
	var cfg: ConfigFile = _load()
	cfg.set_value(SECTION, String(stem), String(medal))
	var dir: Result = Saves.try_make_dir(path.get_base_dir())
	var wr: Result = dir if not dir.ok else Saves.try_write_text(path, cfg.encode_to_text())
	return OK if wr.ok else ERR_CANT_CREATE


static func _load() -> ConfigFile:
	var cfg: ConfigFile = ConfigFile.new()
	var rd: Result = Saves.try_read_text(path)
	if rd.ok:
		var _e: Error = cfg.parse(str(rd.value))
	return cfg
