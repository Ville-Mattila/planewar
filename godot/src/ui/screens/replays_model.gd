class_name ReplaysModel extends RefCounted
## Replays list rules (06 s8 table: EMPTY, LIST, INCOMPATIBLE_VERSION; 06 s8 Replays paragraph).
## Pure: entries are dictionaries {name: String, protocol: int, hash: String} as the local listing returns them.
## NET-42 adds the online entries later through the same dictionary shape.

enum ListState { EMPTY, LIST }
enum RowStatus { OK, INCOMPATIBLE_VERSION }


static func list_state(count: int) -> ListState:
	return ListState.EMPTY if count <= 0 else ListState.LIST


## The rows shown: the newest `replay_cap` entries (the cap is enforced on disk; this guards the list too).
static func visible_count(count: int) -> int:
	return clampi(count, 0, int(StaticParams.param("replay_cap")))


## A file from another PROTOCOL_VERSION or content hash shows INCOMPATIBLE_VERSION (06 s8 Replays).
static func row_status(entry: Dictionary, protocol_version: int, content_hash: String) -> RowStatus:
	var file_protocol: int = StaticParams.int_of(entry, "protocol", -1)
	var file_hash: String = str(entry.get("hash", ""))
	if file_protocol != protocol_version or file_hash != content_hash:
		return RowStatus.INCOMPATIBLE_VERSION
	return RowStatus.OK


static func row_name(entry: Dictionary) -> String:
	return str(entry.get("name", ""))
