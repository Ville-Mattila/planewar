class_name CommandSelection extends RefCounted
## APP-05 (06 s7.2): the selected units of the match: click, box, paint and same-type selection, control groups.
## `say` takes a translated line; `overlay` draws the box and the paint circle.

var selected: SelectionSet = SelectionSet.new()
var groups: ControlGroups = ControlGroups.new()
var picker: CommandPicker = null
var overlay: CommandOverlay = null
var rig: CameraRig = null
var say: Callable = Callable()


func click(pos: Vector2, add: bool) -> void:
	var id: int = picker.pick(pos)
	if id != 0 and picker.controller.view().team(id) == picker.team():
		if add:
			selected.toggle(id)
		else:
			selected.set_ids(PackedInt32Array([id]))
		return
	if id != 0:
		_say(TranslationServer.translate(&"ui.cmd.inspect").format({"name": entity_name(id)}))
		return
	if not add:
		selected.clear()


func box(rect: Rect2, add: bool, on: bool) -> void:
	overlay.box = rect
	overlay.box_on = on
	if on:
		return
	var ids: PackedInt32Array = picker.own_inside(rect.has_point)
	if not add:
		selected.set_ids(ids)
		return
	for id: int in ids:
		selected.add(id)


func paint(center: Vector2, radius: float, on: bool) -> void:
	overlay.paint_center = center
	overlay.paint_radius = radius if on else 0.0
	if on:
		for id: int in picker.own_inside(func(p: Vector2) -> bool: return p.distance_to(center) <= radius):
			selected.add(id)


## Own units of the clicked unit's def inside `view_rect`.
func same(pos: Vector2, view_rect: Rect2) -> void:
	var id: int = picker.pick(pos)
	var v: SimView = picker.controller.view()
	if id == 0 or v.team(id) != picker.team():
		return
	var def: int = v.def_id(id)
	var out: PackedInt32Array = PackedInt32Array()
	for other: int in picker.own_inside(view_rect.has_point):
		if v.def_id(other) == def:
			var _a: bool = out.append(other)
	if out.is_empty():
		var _b: bool = out.append(id)
	selected.set_ids(out)


func assign(slot: int) -> void:
	if slot < 0:
		return
	groups.assign(slot, selected.ids())
	_say(TranslationServer.translate(&"ui.cmd.group_set").format({"n": slot + 1, "count": selected.size()}))


func recall(slot: int, jump: bool) -> void:
	var v: SimView = picker.controller.view()
	var ids: PackedInt32Array = groups.recall(slot, v.alive)
	if ids.is_empty():
		_say(CommandContext.words(picker.controller, "ui.cmd.group_empty").format({"n": slot + 1}))
		return
	selected.set_ids(ids)
	if jump:
		rig.jump_to(centroid().normalized())


func centroid() -> Vector3:
	var sum: Vector3 = Vector3.ZERO
	for id: int in selected.ids():
		sum += picker.controller.view().pos(id)
	return sum / maxf(1.0, float(selected.size()))


func entity_name(id: int) -> String:
	return TranslationServer.translate(DrawerCatalog.name_key(CommandOrders.def_name(picker.controller.view().def_id(id))))


func _say(text: String) -> void:
	if say.is_valid():
		say.call(text)
