class_name DevMatchProduction extends RefCounted
## UX-66: queues the PRODUCE Commands listed in `content/ui/dev_match.json` for the local slot through
## `MatchController.submit` (no new sim API). The list is dev data, outside the content hash.

const SPAWN_OFFSET_M: float = 60.0   ## first dev spawn distance from the factory; the search then steps outward
const MAX_STEPS: int = 64            ## search steps of one unit diameter each
const FILE: String = "res://content/ui/dev_match.json"

var accepted: int = 0
var spawned: int = 0                  ## entries that fell back to a debug spawn
var rejected: PackedStringArray = PackedStringArray()


## Queues every entry whose factory stands; returns the number of accepted Commands. Rejections land in `rejected`
## ("unit: code"): a reason that reads REJECTED_COST means the start funds cannot pay (`needs content`).
func queue_all(mc: MatchController, content: ContentSet, file: String = FILE) -> int:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(file))
	if not parsed is Dictionary:
		var _a: bool = rejected.append("%s: unreadable" % file)
		return 0
	var root: Dictionary = parsed
	var entries: Variant = root.get("produce", [])
	if not entries is Array:
		return 0
	var list: Array = entries
	for e: Variant in list:
		if e is Dictionary:
			var entry: Dictionary = e
			_queue_one(mc, content, entry)
	return accepted


func _queue_one(mc: MatchController, content: ContentSet, e: Dictionary) -> void:
	var unit: StringName = StringName(str(e.get("unit", "")))
	var factory: StringName = StringName(str(e.get("factory", "")))
	if not content.entity_index.has(unit) or not content.entity_index.has(factory):
		var _a: bool = rejected.append("%s: unknown id" % unit)
		return
	var count: int = int(str(e.get("count", 1)))
	var factory_def: int = content.entity_index[factory]
	var unit_def: int = content.entity_index[unit]
	var fid: int = DevMatchPick.own_structure(mc.view(), mc.local_slot(), factory_def)
	if fid == 0:
		var _b: bool = rejected.append("%s: no %s" % [unit, factory])
		return
	var r: CommandResult = mc.submit(Command.produce(mc.local_slot(), fid, unit_def, count))
	if r.code == CommandResult.Code.ACCEPTED:
		accepted += 1
	elif r.code == CommandResult.Code.REJECTED_PREREQ and e.get("spawn_if_prereq_missing", false) == true:
		_debug_spawn(mc, content, unit_def, fid)
		spawned += 1
		var _s: bool = rejected.append("%s: REJECTED_PREREQ, debug spawn (needs content: a PRODUCE-able list)" % unit)
	else:
		var _c: bool = rejected.append("%s: %s" % [unit, CommandResult.Code.keys()[r.code]])


## DEBUG_SPAWN of `unit_def` for the local slot beside `factory`, on the ground, facing away from it, at the first
## distance where the unit and the Chase camera behind it (`ChaseCameraDriver.GROUND_FRAME_K` x bounding radius) are
## outside every structure (UX-67: the camera sat inside the bay next to the Crawler).
func _debug_spawn(mc: MatchController, content: ContentSet, unit_def: int, factory: int) -> void:
	var v: SimView = mc.view()
	var up: Vector3 = v.pos(factory).normalized()
	var side: Vector3 = up.cross(Vector3.UP).normalized()
	var r: float = _unit_radius(content, unit_def)
	var cam_back: float = ChaseCameraDriver.GROUND_FRAME_K * r
	var dist: float = SPAWN_OFFSET_M
	for _i: int in MAX_STEPS:
		if clear_of_structures(v, content, v.pos(factory) + side * dist, r) \
				and clear_of_structures(v, content, v.pos(factory) + side * (dist - cam_back), r):
			break
		dist += 2.0 * r
	var dir: Vector3 = (v.pos(factory) + side * dist).normalized()
	var p: Vector3 = dir * (Sphere.PLANET_RADIUS + mc.terrain().height_at(dir))
	var cmd: Command = CommandPayload.debug_spawn(mc.local_slot(), unit_def, mc.local_slot(), mc.setup.slot_of(mc.local_slot()).team, p, Vector3.ZERO, side)
	var _r: CommandResult = mc.submit(cmd)


## True when `p` (+ `margin`) is outside every structure's footprint circle (half the footprint diagonal).
static func clear_of_structures(v: SimView, content: ContentSet, p: Vector3, margin: float) -> bool:
	var cell: float = WorldDefs.build_cell_m()
	for sid: int in v.structures():
		var sd: StructureDef = content.structures[v.def_id(sid) - DefRanges.STRUCTURE_BASE]
		var radius: float = 0.5 * cell * Vector2(sd.footprint[0], sd.footprint[1]).length()
		if v.pos(sid).distance_to(p) < radius + margin:
			return false
	return true


static func _unit_radius(content: ContentSet, def_id: int) -> float:
	if DefRanges.kind_of(def_id) == DefRanges.K_GROUND:
		return content.ground_units[def_id - DefRanges.GROUND_BASE].bounding_radius
	return content.ships[def_id - DefRanges.SHIP_BASE].bounding_radius
