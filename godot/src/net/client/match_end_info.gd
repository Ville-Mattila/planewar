class_name MatchEndInfo extends RefCounted
## The whole MATCH_END (0x8E) as `ClientSession.match_result` holds it.

var winner_team: int = -1                   ## -1 = no winner
var reason: int = -1                        ## Protocol.MatchEndReason
var tick: int = 0
var result_hash: PackedByteArray = PackedByteArray()
var structure_value: PackedInt32Array = PackedInt32Array()   ## per team (u32 on the wire)
var players: Array[MatchEndRow] = []
