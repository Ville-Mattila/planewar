class_name AlertItem extends RefCounted
## One row of the priority feed (docs/06 s7.4): plain data.

var kind: int = -1                ## AlertKind ordinal; -1 for a chatter line
var lane: StringName = &"alerts"
var priority: int = 3
var subject: int = 0
var pos: Vector3 = Vector3.ZERO
var cell: int = -1                ## interest cell of `pos`
var count: int = 1                ## coalesced repeats ("x2")
var first_s: float = 0.0
var last_s: float = 0.0
var text_id: StringName = &""     ## locale key
var args: Dictionary = {}         ## chatter only
var banner_until_s: float = 0.0   ## P0 centre banner end


func suffix() -> String:
	return "" if count <= 1 else "x%d" % count
