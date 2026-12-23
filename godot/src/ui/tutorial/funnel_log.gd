class_name FunnelLog extends FunnelSink
## In-memory funnel records. Records only while `permitted` (analytics allowed by age band and opt-out, 06 s9.5); default off.

var permitted: bool = false
var _events: Array[Dictionary] = []


func record(event: Dictionary) -> void:
	if permitted:
		_events.append(event.duplicate(true))


func events() -> Array[Dictionary]:
	return _events.duplicate(true)


## Returns the records and forgets them.
func drain() -> Array[Dictionary]:
	var out: Array[Dictionary] = _events
	_events = []
	return out
