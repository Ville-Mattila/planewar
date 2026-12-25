extends GdUnitTestSuite
## APP-02: no script that an export preset ships may name a class of a script the preset leaves out (the exported build
## would log "Identifier not declared" at start and the script would not compile).


func _scripts(dir: String, out: PackedStringArray) -> void:
	for f: String in DirAccess.get_files_at("res://" + dir):
		if f.ends_with(".gd"):
			var _a: bool = out.push_back(dir.path_join(f))
	for d: String in DirAccess.get_directories_at("res://" + dir):
		_scripts(dir.path_join(d), out)


static func _excluded(path: String, patterns: PackedStringArray) -> bool:
	for p: String in patterns:
		if path.match(p.strip_edges().replace("**", "*")):
			return true
	return false


func test_shipped_scripts_name_no_excluded_class() -> void:
	var cfg: ConfigFile = ConfigFile.new()
	assert_int(cfg.load("res://export_presets.cfg")).is_equal(OK)
	var all: PackedStringArray = PackedStringArray()
	_scripts("src", all)
	var named: RegEx = RegEx.create_from_string("(?m)^class_name (\\w+)")
	var code: Dictionary[String, String] = {}
	for path: String in all:
		var text: String = FileAccess.get_file_as_string("res://" + path)
		var comments: RegEx = RegEx.create_from_string("(?m)#.*$")
		code[path] = comments.sub(text, "", true)
	var bad: PackedStringArray = PackedStringArray()
	for section: String in cfg.get_sections():
		if not cfg.has_section_key(section, "exclude_filter"):
			continue
		var filter: String = cfg.get_value(section, "exclude_filter")
		var patterns: PackedStringArray = filter.split(",", false)
		var gone: Array[String] = []
		for path: String in all:
			var m: RegExMatch = named.search(code[path])
			if m != null and _excluded(path, patterns):
				gone.append(m.get_string(1))
		assert_array(gone).contains(["DevMatch"])
		var word: RegEx = RegEx.create_from_string("\\b(%s)\\b" % "|".join(PackedStringArray(gone)))
		for path: String in all:
			var hit: RegExMatch = word.search(code[path]) if not _excluded(path, patterns) else null
			if hit != null:
				var line: String = "%s names %s" % [path, hit.get_string(1)]
				if not bad.has(line):
					var _b: bool = bad.push_back(line)
	assert_array(Array(bad)).is_empty()


func test_shipped_files_load_no_excluded_path_and_carry_the_offered_maps() -> void:
	var cfg: ConfigFile = ConfigFile.new()
	assert_int(cfg.load("res://export_presets.cfg")).is_equal(OK)
	var all: PackedStringArray = PackedStringArray()
	_scripts("src", all)
	var literal: RegEx = RegEx.create_from_string("\"res://([^\"%]+\\.(?:gd|tscn|json))\"")
	for section: String in cfg.get_sections():
		if not cfg.has_section_key(section, "exclude_filter"):
			continue
		var preset: String = cfg.get_value(section.trim_suffix(".options"), "name", "")
		var excluded: String = cfg.get_value(section, "exclude_filter")
		var included: String = cfg.get_value(section, "include_filter")
		var out: PackedStringArray = excluded.split(",", false)
		var bad: PackedStringArray = PackedStringArray()
		for path: String in all:
			if _excluded(path, out):
				continue
			for m: RegExMatch in literal.search_all(FileAccess.get_file_as_string("res://" + path)):
				if m.get_string(1).contains("dev_match"):
					var _a: bool = bad.push_back("%s: %s loads %s" % [preset, path, m.get_string(1)])
		assert_array(Array(bad)).is_empty()
		if preset.begins_with("web_"):
			continue   # the spike and review builds have no skirmish menu of their own
		# The baked map faces are not resources: they ship only through include_filter.
		var maps: PackedStringArray = StaticParams.id_list("skirmish_maps")
		if preset == "web":
			maps = PackedStringArray(["cradle"])   # 20 MB budget: the others wait for map packs
		for map: String in maps:
			var face: String = "content/maps/%s/face0.height.u16" % map
			assert_bool(_excluded(face, included.split(",", false)) and not _excluded(face, out)) \
					.override_failure_message("%s does not ship %s" % [preset, face]).is_true()
		# Test maps stay out of players' builds; the server keeps tiny_test (04 s2.3, debug builds only).
		var test_maps: PackedStringArray = PackedStringArray(["s_world1_r6000"])
		if preset != "linux_server":
			var _t: bool = test_maps.push_back("tiny_test")
		for map: String in test_maps:
			assert_bool(_excluded("content/maps/%s/face0.height.u16" % map, out)) \
					.override_failure_message("%s ships %s" % [preset, map]).is_true()
