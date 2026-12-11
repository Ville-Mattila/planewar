class_name DevMatchProduction extends RefCounted
## UX-66: queues the PRODUCE Commands listed in `content/ui/dev_match.json` for the local slot through
## `MatchController.submit` (no new sim API). The list is dev data, outside the content hash.

const SPAWN_OFFSET_M: float = 60.0   ## dev spawn distance from the factory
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
		_debug_spawn(mc, unit_def, fid)
		spawned += 1
		var _s: bool = rejected.append("%s: REJECTED_PREREQ, debug spawn (needs content: a PRODUCE-able list)" % unit)
	else:
		var _c: bool = rejected.append("%s: %s" % [unit, CommandResult.Code.keys()[r.code]])


## DEBUG_SPAWN of `unit_def` for the local slot a fixed offset from `factory`, on the ground.
func _debug_spawn(mc: MatchController, unit_def: int, factory: int) -> void:
	var v: SimView = mc.view()
	var up: Vector3 = v.pos(factory).normalized()
	var side: Vector3 = up.cross(Vector3.UP).normalized()
	var dir: Vector3 = (v.pos(factory) + side * SPAWN_OFFSET_M).normalized()
	var p: Vector3 = dir * (Sphere.PLANET_RADIUS + mc.terrain().height_at(dir))
	var cmd: Command = CommandPayload.debug_spawn(mc.local_slot(), unit_def, mc.local_slot(), mc.setup.slot_of(mc.local_slot()).team, p, Vector3.ZERO, side)
	var _r: CommandResult = mc.submit(cmd)
