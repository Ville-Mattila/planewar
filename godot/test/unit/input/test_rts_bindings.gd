extends GdUnitTestSuite
## UX-71: one row per 06 s3.3 action and class (Gamepad, KBM) through a real InputRouter. The doc table is read from
## docs/06, so a row added or renamed there without a binding here fails.

const AT: Vector2 = Vector2(120.0, 80.0)
const C: Vector2 = RtsInputKit.CENTRE

var _router: InputRouter


func before_test() -> void:
	_router = auto_free(InputRouter.new()) as InputRouter


static func _tap_key(code: int) -> Array:
	return [["key", code, true], ["key", code, false]]


static func _tap_pad(button: int) -> Array:
	return [["pad", button, true], ["pad", button, false]]


static func _click(button: int, props: Dictionary = {}) -> Array:
	return [["mouse", button, true, AT, props], ["mouse", button, false, AT, props]]


## action -> class -> list of [steps, expected kinds, payload subset of the last intent].
static func _table() -> Dictionary:
	var pan: StringName = Intents.CAM_PAN_VEL
	return {
		"Pan": {
			"pad": [[[["axis", JOY_AXIS_LEFT_X, 1.0]], [pan], {&"vel": Vector2(1, 0)}]],
			"kbm": [[[["key", KEY_W, true]], [pan], {&"vel": Vector2(0, 1)}],
				[[["key", KEY_LEFT, true]], [pan], {&"vel": Vector2(-1, 0)}],
				[[["motion", Vector2(998, 300)]], [pan], {&"vel": Vector2(1, 0)}]],
		},
		"Zoom": {
			"pad": [[[["axis", JOY_AXIS_TRIGGER_RIGHT, 1.0], ["tick"]], [Intents.CAM_ZOOM], {}]],
			"kbm": [[[["mouse", MOUSE_BUTTON_WHEEL_UP, true, AT]], [Intents.CAM_ZOOM], {&"anchor": AT}]],
		},
		"Rotate heading": {
			"pad": [[[["axis", JOY_AXIS_RIGHT_X, 1.0], ["tick"]], [Intents.CAM_ROTATE], {}]],
			"kbm": [[[["key", KEY_Q, true], ["tick"]], [Intents.CAM_ROTATE], {}],
				[[["motion", AT, {"button_mask": MOUSE_BUTTON_MASK_MIDDLE, "relative": Vector2(9, 0)}]], [Intents.CAM_ROTATE], {}]],
		},
		"Tilt (Tactical)": {
			"pad": [[[["axis", JOY_AXIS_RIGHT_Y, 1.0], ["tick"]], [Intents.CAM_TILT], {}]],
			"kbm": [[[["motion", AT, {"button_mask": MOUSE_BUTTON_MASK_MIDDLE, "relative": Vector2(0, 9)}]], [Intents.CAM_TILT], {}]],
		},
		"Tactical/Commander snap": {
			"pad": [[_tap_pad(JOY_BUTTON_BACK), [Intents.CAM_TIER_TOGGLE], {&"pos": C}]],
			"kbm": [[_tap_key(KEY_TAB), [Intents.CAM_TIER_TOGGLE], {}]],
		},
		"Home": {
			"pad": [[_tap_pad(JOY_BUTTON_LEFT_STICK), [Intents.CAM_HOME], {}]],
			"kbm": [[_tap_key(KEY_H), [Intents.CAM_HOME], {}]],
		},
		"Select": {
			"pad": [[_tap_pad(JOY_BUTTON_A), [Intents.SELECT], {&"pos": C, &"add": false}]],
			"kbm": [[_click(MOUSE_BUTTON_LEFT), [Intents.SELECT], {&"pos": AT, &"add": false}]],
		},
		"Add / remove one": {
			"pad": [[[["pad", JOY_BUTTON_A, true], ["wait", 350]], [Intents.SELECT_PAINT], {&"add": true, &"on": true}]],
			"kbm": [[_click(MOUSE_BUTTON_LEFT, {"shift_pressed": true}), [Intents.SELECT], {&"pos": AT, &"add": true}]],
		},
		"Box / paint select": {
			"pad": [[[["pad", JOY_BUTTON_A, true], ["wait", 350], ["pad", JOY_BUTTON_A, false]],
				[Intents.SELECT_PAINT, Intents.SELECT_PAINT], {&"center": C, &"on": false}]],
			"kbm": [[[["mouse", MOUSE_BUTTON_LEFT, true, AT], ["motion", Vector2(200, 140)], ["mouse", MOUSE_BUTTON_LEFT, false, Vector2(200, 140)]],
				[Intents.SELECT_BOX, Intents.SELECT_BOX], {&"rect": Rect2(AT, Vector2(80, 60)), &"add": false, &"on": false}]],
		},
		"Same type on screen": {
			"pad": [[_tap_pad(JOY_BUTTON_A) + [["wait", 100]] + _tap_pad(JOY_BUTTON_A), [Intents.SELECT, Intents.SELECT_SAME], {&"pos": C}]],
			"kbm": [[_click(MOUSE_BUTTON_LEFT) + [["wait", 100]] + _click(MOUSE_BUTTON_LEFT), [Intents.SELECT, Intents.SELECT_SAME], {&"pos": AT}]],
		},
		"Clear": {
			"pad": [[[["ctx", &"has_selection"]] + _tap_pad(JOY_BUTTON_B), [Intents.DESELECT], {}]],
			"kbm": [[[["ctx", &"has_selection"]] + _tap_key(KEY_ESCAPE), [Intents.DESELECT], {}],
				[_click(MOUSE_BUTTON_LEFT), [Intents.SELECT], {&"add": false}]],   # empty ground: the picking layer clears
		},
		"Context order / rally": {
			"pad": [[_tap_pad(JOY_BUTTON_X), [Intents.ORDER_CONTEXT], {&"pos": C, &"add": false}]],
			"kbm": [[_click(MOUSE_BUTTON_RIGHT), [Intents.ORDER_CONTEXT], {&"pos": AT, &"add": false}]],
		},
		"Order menu": {
			"pad": [[[["pad", JOY_BUTTON_X, true], ["wait", 400], ["pad", JOY_BUTTON_X, false]],
				[Intents.ORDER_MENU, Intents.ORDER_MENU], {&"open": false}]],
			"kbm": [[[["mouse", MOUSE_BUTTON_RIGHT, true, AT], ["wait", 400]], [Intents.ORDER_MENU], {&"pos": AT, &"open": true}],
				[_tap_key(KEY_O), [Intents.ORDER_MENU], {&"open": true}]],
		},
		"Possess": {
			"pad": [[_tap_pad(JOY_BUTTON_Y), [Intents.POSSESS], {&"pos": C}]],
			"kbm": [[[["motion", AT]] + _tap_key(KEY_R), [Intents.POSSESS], {&"pos": AT}]],
		},
		"Quick Fly": {
			"pad": [[[["pad", JOY_BUTTON_Y, true], ["wait", 500], ["pad", JOY_BUTTON_Y, false]], [Intents.QUICK_FLY], {}]],
			"kbm": [[_tap_key(KEY_F), [Intents.QUICK_FLY], {}]],
		},
		"Jump to alert": {
			"pad": [[_tap_pad(JOY_BUTTON_RIGHT_SHOULDER), [Intents.JUMP_ALERT], {&"index": -1}],
				[_tap_pad(JOY_BUTTON_RIGHT_SHOULDER) + [["wait", 500]] + _tap_pad(JOY_BUTTON_RIGHT_SHOULDER),
				[Intents.JUMP_ALERT, Intents.JUMP_ALERT], {&"index": 1}]],
			"kbm": [[_tap_key(KEY_SPACE), [Intents.JUMP_ALERT], {&"index": -1}]],
		},
		"Control groups": {
			"pad": [[_tap_pad(JOY_BUTTON_DPAD_UP), [Intents.GROUP_SELECT], {&"slot": 0}],
				[_tap_pad(JOY_BUTTON_DPAD_LEFT) + [["wait", 100]] + _tap_pad(JOY_BUTTON_DPAD_LEFT),
				[Intents.GROUP_SELECT, Intents.GROUP_JUMP], {&"slot": 3}],
				[[["pad", JOY_BUTTON_DPAD_RIGHT, true], ["wait", 600], ["pad", JOY_BUTTON_DPAD_RIGHT, false]], [Intents.GROUP_ASSIGN], {&"slot": 1}]],
			"kbm": [[_tap_key(KEY_1), [Intents.GROUP_SELECT], {&"slot": 0}],
				[_tap_key(KEY_9) + [["wait", 100]] + _tap_key(KEY_9), [Intents.GROUP_SELECT, Intents.GROUP_JUMP], {&"slot": 8}],
				[[["key", KEY_3, true], ["wait", 500], ["key", KEY_3, false]], [Intents.GROUP_ASSIGN], {&"slot": 2}],
				[[["key", KEY_4, true, {"ctrl_pressed": true}], ["key", KEY_4, false]], [Intents.GROUP_ASSIGN], {&"slot": 3}]],
		},
		"Production / build": {
			"pad": [[_tap_pad(JOY_BUTTON_LEFT_SHOULDER), [Intents.DRAWER], {&"open": true}],
				[[["ctx", &"drawer_focused"]] + _tap_pad(JOY_BUTTON_RIGHT_SHOULDER), [Intents.DRAWER], {&"steps": 1}],
				[[["ctx", &"drawer_focused"]] + _tap_pad(JOY_BUTTON_LEFT_SHOULDER), [Intents.DRAWER], {&"steps": -1}]],
			"kbm": [[_tap_key(KEY_B), [Intents.DRAWER], {&"index": 0}], [_tap_key(KEY_N), [Intents.DRAWER], {&"index": 1}]],
		},
		"Placement": {
			"pad": [[[["ctx", &"placement_armed"], ["axis", JOY_AXIS_LEFT_X, 1.0], ["tick"]], [Intents.CAM_PAN_VEL, Intents.BUILD_MOVE], {&"pos": C}],
				[[["ctx", &"placement_armed"]] + _tap_pad(JOY_BUTTON_RIGHT_SHOULDER), [Intents.BUILD_ROTATE], {&"steps": 1}],
				[[["ctx", &"placement_armed"]] + _tap_pad(JOY_BUTTON_A), [Intents.BUILD_CONFIRM], {&"pos": C}],
				[[["ctx", &"placement_armed"]] + _tap_pad(JOY_BUTTON_B), [Intents.BUILD_CANCEL], {}]],
			"kbm": [[[["ctx", &"placement_armed"], ["motion", AT]], [Intents.BUILD_MOVE], {&"pos": AT}],
				[[["ctx", &"placement_armed"]] + _tap_key(KEY_T), [Intents.BUILD_ROTATE], {&"steps": 1}],
				[[["ctx", &"placement_armed"]] + _click(MOUSE_BUTTON_LEFT), [Intents.BUILD_CONFIRM], {&"pos": AT}],
				[[["ctx", &"placement_armed"]] + _click(MOUSE_BUTTON_RIGHT), [Intents.BUILD_CANCEL], {}],
				[[["ctx", &"placement_armed"]] + _tap_key(KEY_ESCAPE), [Intents.BUILD_CANCEL], {}]],
		},
		"Follow selection": {
			"pad": [[[["pad", JOY_BUTTON_X, true], ["wait", 400]], [Intents.ORDER_MENU], {&"open": true}]],   # radial "Follow"
			"kbm": [[_tap_key(KEY_V), [Intents.ORDER], {&"order": &"follow"}]],
		},
		"Ping": {
			"pad": [[_tap_pad(JOY_BUTTON_RIGHT_STICK), [Intents.PING], {&"pos": C}],
				[[["pad", JOY_BUTTON_RIGHT_STICK, true], ["wait", 400], ["pad", JOY_BUTTON_RIGHT_STICK, false]],
				[Intents.PING_WHEEL, Intents.PING_WHEEL], {&"open": false}]],
			"kbm": [[[["motion", AT]] + _tap_key(KEY_G), [Intents.PING], {&"pos": AT}]],
		},
		"Exit peek": {
			"pad": [[[["peek"]] + _tap_pad(JOY_BUTTON_BACK), [Intents.PEEK], {&"on": false}],
				[[["peek"]] + _tap_pad(JOY_BUTTON_B), [Intents.PEEK], {&"on": false}]],
			"kbm": [[[["peek"]] + _tap_key(KEY_TAB), [Intents.PEEK], {&"on": false}]],
		},
		"Roster / scoreboard": {
			"pad": [[_tap_pad(JOY_BUTTON_START), [Intents.MENU], {}]],   # Menu > Players
			"kbm": [[_tap_key(KEY_P), [Intents.ROSTER], {}]],
		},
	}


## The action column of the 06 s3.3 table, as written in the doc.
func _doc_rows() -> PackedStringArray:
	var path: String = ProjectSettings.globalize_path("res://").path_join("../docs/06-platforms-input-ux.md")
	var text: String = FileAccess.get_file_as_string(path)
	var section: String = text.get_slice("### 3.3 Tactical and Commander", 1).get_slice("\n### ", 0)
	var out: PackedStringArray = PackedStringArray()
	for line: String in section.split("\n"):
		if not line.begins_with("|"):
			continue
		var head: String = line.get_slice("|", 1).strip_edges()
		if head != "Action" and not head.begins_with("---"):
			var _a: bool = out.append(head)
	return out


func test_every_doc_row_has_a_binding_for_both_classes() -> void:
	var table: Dictionary = _table()
	var rows: PackedStringArray = _doc_rows()
	assert_int(rows.size()).is_greater(20)
	for row: String in rows:
		assert_bool(table.has(row)).override_failure_message("06 s3.3 row without a binding: " + row).is_true()
		if table.has(row):
			for cls: String in ["pad", "kbm"]:
				assert_bool(not (table[row].get(cls, []) as Array).is_empty()) \
					.override_failure_message("%s has no %s binding" % [row, cls]).is_true()
	assert_int(table.size()).is_equal(rows.size())


func test_every_binding_emits_its_intents() -> void:
	var table: Dictionary = _table()
	for row: String in table:
		for cls: String in table[row]:
			for case: Array in table[row][cls]:
				_run_case("%s / %s %s" % [row, cls, case[0]], case[0], case[1], case[2])


func _run_case(label: String, steps: Array, kinds: Array, payload: Dictionary) -> void:
	var router: InputRouter = auto_free(InputRouter.new()) as InputRouter
	var kit: RtsInputKit = RtsInputKit.new(router)
	var list: Array = steps
	if list[0][0] == "peek":
		router.set_mode(InputRouter.Mode.PEEK)
		list = steps.slice(1)
	kit.play(list)
	var want: Array[StringName] = []
	want.assign(kinds)
	assert_array(kit.kinds()).override_failure_message("%s: got %s" % [label, kit.got]).is_equal(want)
	if kit.got.is_empty():
		return
	var p: Dictionary = kit.got.back()[1]
	for key: StringName in payload:
		assert_that(p.get(key)).override_failure_message("%s: %s in %s" % [label, key, p]).is_equal(payload[key])


func test_nothing_but_camera_free_modes_emits_in_flight_or_menu() -> void:
	var kit: RtsInputKit = RtsInputKit.new(_router)
	for mode: InputRouter.Mode in [InputRouter.Mode.MENU, InputRouter.Mode.FLIGHT, InputRouter.Mode.TURRET,
			InputRouter.Mode.GROUND, InputRouter.Mode.TEXT]:
		_router.set_mode(mode)
		kit.play(_tap_key(KEY_R) + _tap_key(KEY_F) + _click(MOUSE_BUTTON_LEFT) + _tap_pad(JOY_BUTTON_Y)
			+ _tap_pad(JOY_BUTTON_B) + _tap_key(KEY_ESCAPE) + [["wait", 1000]])
	assert_array(kit.kinds()).is_empty()
