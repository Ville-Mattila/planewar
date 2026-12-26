class_name MissionCatalog extends RefCounted
## APP-03: the mission files the campaign screens name. The screens use the ids `m1`, `m2`... (static_screens.json); a
## file is `mNN_<id>.json` (02 s16.3). A file stem passes through, so boot and saves can name the file itself.

const DEFAULT_DIR: String = "res://content/campaign/"
const EXT: String = ".json"
const HIDDEN_ASSISTS: PackedStringArray = ["pilot"]   ## offered again when FEAT-37 places the wingmen

static var dir: String = DEFAULT_DIR   ## test seam: a fixture directory


## The file stem of `id` ("m1" or "m01_landfall"), &"" when no file is there.
static func stem_of(id: StringName) -> StringName:
	var name: String = String(id)
	if name.is_empty():
		return &""
	if FileAccess.file_exists(dir.path_join(name + EXT)):
		return id
	var number: String = name.trim_prefix("m")
	if not number.is_valid_int():
		return &""
	var prefix: String = "m%02d_" % number.to_int()
	var best: String = ""
	for f: String in DirAccess.get_files_at(dir):
		if f.begins_with(prefix) and f.ends_with(EXT) and (best.is_empty() or f < best):
			best = f
	return StringName(best.trim_suffix(EXT))


## The parsed mission of `id` (its `errors` say why it cannot run); null when no file is there.
static func load_def(id: StringName) -> MissionDef:
	var stem: StringName = stem_of(id)
	if stem == &"":
		return null
	return MissionDef.from_json(FileAccess.get_file_as_string(dir.path_join(String(stem) + EXT)))


## The campaign screen's id of a file stem ("m01_landfall" -> "m1"); the stem itself when it has no number.
static func screen_id(stem: StringName) -> StringName:
	var head: String = String(stem).get_slice("_", 0).trim_prefix("m")
	return StringName("m%d" % head.to_int()) if head.is_valid_int() else stem


## The assist options the briefing offers for `id` (02 s16.3 `assist_options`).
static func assist_options(id: StringName) -> PackedStringArray:
	var def: MissionDef = load_def(id)
	var out: PackedStringArray = PackedStringArray()
	if def == null or not def.is_valid():
		return out
	for a: String in def.assist_options:
		if not HIDDEN_ASSISTS.has(a):
			var _p: bool = out.append(a)
	return out


## SHA-256 of the mission file's text (line ends aside), "" when no file is there: a save names the file it was made on.
static func hash_of(id: StringName) -> String:
	var stem: StringName = stem_of(id)
	if stem == &"":
		return ""
	return FileAccess.get_file_as_string(dir.path_join(String(stem) + EXT)).replace("\r", "").sha256_text()
