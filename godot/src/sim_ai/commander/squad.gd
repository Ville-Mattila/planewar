class_name Squad extends RefCounted
## One squad of a Commander bot (05 s7.6; AI-27): its plan (kind, target, rally, band, the planned route risk and
## value), its members and leader, its state (FORM, INGRESS, STRIKE, EGRESS, DONE) and when it entered it. A handful
## per bot; `SquadRunner` steps it, `MilitaryManager` owns it. S4 bytes: `write` / `read` (every field).

enum Kind { RAID, SIEGE }
enum State { FORM, INGRESS, STRIKE, EGRESS, DONE }

const MAX_MEMBERS: int = 16        ## one ORDER carries every member (OrderSpec.WIRE_MAX_IDS 32)
const HEADER_BYTES: int = 98       ## the fixed part of `write`

var kind: Kind = Kind.RAID
var state: State = State.FORM
var slot: int = 0                  ## the bot's player slot
var target: int = 0                ## EntityId of the current target (0: a public point, resolved at STRIKE)
var target_pos: Vector3 = Vector3.ZERO   ## ground point of the target at plan / last sight
var rally: Vector3 = Vector3.ZERO  ## the FORM / EGRESS point (in the air)
var band: int = 0                  ## ThreatMap band of the route (AIR_DECK raids, AIR_LOW sieges)
var plan_risk: float = 0.0         ## route risk rally -> target at plan time
var value0: float = 0.0            ## Ore value of the members at launch
var lost: float = 0.0              ## Ore value of the members that died
var members: PackedInt32Array = PackedInt32Array()
var member_value: PackedFloat32Array = PackedFloat32Array()   ## Ore value of each member (by index; a loss adds it to `lost`)
var leader: int = 0
var defender: int = 0              ## the fighters' current STRIKE target in a siege (0: the squad target)
var since: int = 0                 ## tick the state was entered
var launched: int = 0              ## tick of the plan
var issued: bool = false           ## the current state's orders were accepted
var aborted: bool = false          ## ABORT fired (05 s7.6): EGRESS early
var struck: bool = false           ## reached STRIKE at least once


func enter(s: State, tick: int) -> void:
	state = s
	since = tick
	issued = false


func has(id: int) -> bool:
	return members.has(id)


func write(b: StreamPeerBuffer) -> void:
	b.put_u8(kind)
	b.put_u8(state)
	b.put_u8(slot)
	b.put_32(target)
	_put_v3(b, target_pos)
	_put_v3(b, rally)
	b.put_u8(band)
	b.put_double(plan_risk)
	b.put_double(value0)
	b.put_double(lost)
	b.put_32(leader)
	b.put_32(defender)
	b.put_32(since)
	b.put_32(launched)
	b.put_u8((1 if issued else 0) | (2 if aborted else 0) | (4 if struck else 0))
	b.put_u8(members.size())
	for i: int in members.size():
		b.put_32(members[i])
		b.put_float(member_value[i])


## Null on truncated bytes, an unknown kind or state, or a member count above MAX_MEMBERS.
static func read(b: StreamPeerBuffer) -> Squad:
	if b.get_available_bytes() < HEADER_BYTES:
		return null
	var q: Squad = Squad.new()
	var k: int = b.get_u8()
	var st: int = b.get_u8()
	if k > Kind.SIEGE or st > State.DONE:
		return null
	q.kind = k as Kind
	q.state = st as State
	q.slot = b.get_u8()
	q.target = b.get_32()
	q.target_pos = _get_v3(b)
	q.rally = _get_v3(b)
	q.band = b.get_u8()
	q.plan_risk = b.get_double()
	q.value0 = b.get_double()
	q.lost = b.get_double()
	q.leader = b.get_32()
	q.defender = b.get_32()
	q.since = b.get_32()
	q.launched = b.get_32()
	var f: int = b.get_u8()
	q.issued = (f & 1) != 0
	q.aborted = (f & 2) != 0
	q.struck = (f & 4) != 0
	var n: int = b.get_u8()
	if n > MAX_MEMBERS or b.get_available_bytes() < 8 * n:
		return null
	for _i: int in n:
		var _a: bool = q.members.push_back(b.get_32())
		var _b: bool = q.member_value.push_back(b.get_float())
	return q


## Drops member `i` (its value is added to `lost` when `dead`).
func drop(i: int, dead: bool) -> void:
	if dead:
		lost += member_value[i]
	if members[i] == leader:
		leader = 0
	members.remove_at(i)
	member_value.remove_at(i)


static func _put_v3(b: StreamPeerBuffer, v: Vector3) -> void:
	b.put_double(v.x)
	b.put_double(v.y)
	b.put_double(v.z)


static func _get_v3(b: StreamPeerBuffer) -> Vector3:
	return Vector3(b.get_double(), b.get_double(), b.get_double())
