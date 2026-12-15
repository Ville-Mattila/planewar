class_name AlertFeed extends RefCounted
## The single priority feed (docs/06 s7.4, R0 C3-21): lanes banner / alerts / chatter / Adjutant, coalescing of the same
## kind in the same interest cell within `feed_coalesce_s`, newest first, `feed_rows_*` rows per profile, expiry after
## `feed_expire_s`, a lane filter, and the P0 centre banner. Pure: the host passes the clock; numbers from rts.json.

const CHATTER: StringName = &"chatter"
const BANNER: StringName = &"banner"

var items: Array[AlertItem] = []
var _hidden: Dictionary = {}   ## lane -> true


var last_was_new: bool = false   ## the last push made a new row (the host plays the sound / banner), not a coalesce


## ALERT event (a = AlertKind, b = subject, pos). Returns the item, or null for another event kind.


func on_event(e: SimEvent, now_s: float) -> AlertItem:
	if e.kind != SimEvent.Kind.ALERT:
		return null
	return push(e.a, e.b, e.pos, now_s)


func push(kind: int, subject: int, pos: Vector3, now_s: float) -> AlertItem:
	var cell: int = Sphere.cell_of(pos.normalized(), Sphere.GRID_INTEREST) if pos != Vector3.ZERO else -1
	for it: AlertItem in items:
		if it.kind == kind and it.cell == cell and now_s - it.last_s <= RtsParams.param("feed_coalesce_s"):
			it.count += 1
			it.last_s = now_s
			it.pos = pos
			it.subject = subject
			last_was_new = false
			return it
	var n: AlertItem = AlertItem.new()
	n.kind = kind
	n.lane = AlertDefs.lane(kind)
	n.priority = AlertDefs.priority(kind)
	n.subject = subject
	n.pos = pos
	n.cell = cell
	n.first_s = now_s
	n.last_s = now_s
	n.text_id = AlertDefs.text_id(kind)
	if n.priority == 0:
		n.banner_until_s = now_s + RtsParams.param("feed_banner_s")
	items.append(n)
	last_was_new = true
	return n


## SL-3 ChatterDirector line: a locale key and its arguments, never coalesced.
func push_chatter(text_id: StringName, args: Dictionary, now_s: float) -> AlertItem:
	var n: AlertItem = AlertItem.new()
	n.lane = CHATTER
	n.priority = 3
	n.first_s = now_s
	n.last_s = now_s
	n.text_id = text_id
	n.args = args
	items.append(n)
	last_was_new = true
	return n


## Drops items older than `feed_expire_s`.
func expire(now_s: float) -> void:
	var keep: Array[AlertItem] = []
	for it: AlertItem in items:
		if now_s - it.last_s <= RtsParams.param("feed_expire_s"):
			keep.append(it)
	items = keep


static func max_rows(profile: UiScale.Profile) -> int:
	return int(RtsParams.param("feed_rows_compact" if profile == UiScale.Profile.COMPACT else "feed_rows_regular"))


## Newest first (by last update), visible lanes only, at most `limit` rows, expired items skipped.
func rows(now_s: float, limit: int) -> Array[AlertItem]:
	var out: Array[AlertItem] = []
	var sorted: Array[AlertItem] = items.duplicate()
	sorted.sort_custom(func(a: AlertItem, b: AlertItem) -> bool: return a.last_s > b.last_s)
	for it: AlertItem in sorted:
		if out.size() >= limit:
			break
		if now_s - it.last_s > RtsParams.param("feed_expire_s") or is_hidden(it.lane):
			continue
		out.append(it)
	return out


## The P0 banner to show now (newest first), or null.
func banner(now_s: float) -> AlertItem:
	var best: AlertItem = null
	for it: AlertItem in items:
		if it.banner_until_s > now_s and (best == null or it.first_s > best.first_s):
			best = it
	return best


func is_hidden(lane: StringName) -> bool:
	return _hidden.has(lane)


## Filter button: flips a lane. The P0 banner lane cannot be hidden (feed_hideable_lanes). Returns whether it changed.
func toggle_lane(lane: StringName) -> bool:
	if not RtsParams.names("feed_hideable_lanes").has(lane):
		return false
	if _hidden.has(lane):
		var _e: bool = _hidden.erase(lane)
	else:
		_hidden[lane] = true
	return true
