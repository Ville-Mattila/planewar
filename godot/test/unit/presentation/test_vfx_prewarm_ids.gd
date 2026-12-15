extends GdUnitTestSuite
## ART-18: `content/vfx_prewarm.json` covers every effect id (07 s6): the catalog, every `vfx_*` a def names in its
## `presentation` block, and every `&"vfx_*"` literal the presentation code can spawn. No dangling ids, no duplicates.

const SRC_ROOT: String = "res://src/presentation"
const DEFS_DIR: String = "res://content/defs"
const ID_PATTERN: String = "vfx_[a-z0-9_]+"


func _listed() -> PackedStringArray:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(VfxPrewarm.LIST_PATH))
	var d: Dictionary = parsed
	var out: PackedStringArray = PackedStringArray()
	for e: Variant in d["effects"]:
		var _a: bool = out.push_back(str(e))
	return out


func _scan(dir: String, regex: RegEx, found: Dictionary) -> void:
	for f: String in DirAccess.get_files_at(dir):
		if f.ends_with(".gd") or f.ends_with(".json"):
			var text: String = FileAccess.get_file_as_string(dir + "/" + f)
			for m: RegExMatch in regex.search_all(text):
				found[m.get_string(1)] = dir + "/" + f
	for sub: String in DirAccess.get_directories_at(dir):
		_scan(dir + "/" + sub, regex, found)


func test_file_lists_every_catalog_id_once() -> void:
	var listed: PackedStringArray = _listed()
	assert_int(listed.size()).is_equal(VfxCatalog.ids().size())
	for id: String in VfxCatalog.ids():
		assert_bool(listed.has(id)).is_true()


func test_no_dangling_ids() -> void:
	for id: String in _listed():
		assert_bool(VfxCatalog.has(StringName(id))).is_true()


func test_load_list_reads_the_file_not_the_fallback() -> void:
	assert_array(Array(VfxPrewarm.load_list())).is_equal(Array(_listed()))


func test_every_id_referenced_by_defs_is_listed() -> void:
	var rx: RegEx = RegEx.create_from_string("\"(" + ID_PATTERN + ")\"")
	var found: Dictionary = {}
	_scan(DEFS_DIR, rx, found)
	assert_int(found.size()).is_greater(0)
	var listed: PackedStringArray = _listed()
	for id: String in found:
		assert_bool(listed.has(id)).override_failure_message("def id not pre-warmed: " + id).is_true()


func test_every_id_the_presentation_code_spawns_is_listed() -> void:
	var rx: RegEx = RegEx.create_from_string("&\"(" + ID_PATTERN + ")\"")
	var found: Dictionary = {}
	_scan(SRC_ROOT, rx, found)
	assert_int(found.size()).is_greater(0)
	var listed: PackedStringArray = _listed()
	for id: String in found:
		assert_bool(listed.has(id)).override_failure_message("code id not pre-warmed: " + id).is_true()

