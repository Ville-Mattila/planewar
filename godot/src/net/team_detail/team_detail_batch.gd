class_name TeamDetailBatch extends RefCounted
## One team's TEAM_DETAIL rows at one tick (NET-20; 03 s4.2 row 12): gathered once, diffed by every client's
## `TeamDetailSender.send`. Key = section << 16 | index, in wire order; `ids` = the EntityId (or field / slot) per key.

var rows: Dictionary = {}
var ids: Dictionary = {}


func put(section: int, index: int, id: int, row: PackedByteArray) -> void:
	var key: int = (section << 16) | index
	rows[key] = row
	ids[key] = id
