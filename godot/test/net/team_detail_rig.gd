class_name TeamDetailRig extends RefCounted
## Timing here is measurement only (build_us is printed, never asserted):
## timing: runaway guards only (R0 B.17 A-97)
## NET-39 helper: one TeamDetailSender feeding one client TeamDetailState through the codec, with the client roster kept
## in step with the sim's own-team entities (the ENTITY_META stand-in), plus the comparison against the server's rows.

var view: SimView
var team: int = 0
var slots: PackedInt32Array = PackedInt32Array()
var sender: TeamDetailSender
var roster: Roster = Roster.new()
var state: TeamDetailState
var defs: NetDefs
var bytes: int = 0
var messages: int = 0
var full_bytes: int = 0
var build_us: PackedFloat32Array = PackedFloat32Array()   ## TeamDetailSender.build alone, per send


func _init(sim_view: SimView, team_id: int, content: ContentSet) -> void:
	view = sim_view
	team = team_id
	defs = NetDefs.new(content)
	sender = TeamDetailSender.new(defs)
	state = TeamDetailState.new(roster)
	for s: int in 8:
		if view.player_state(s).kind != PlayerStateView.new().kind:
			var _a: bool = slots.push_back(s)


func own_ids() -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for id: int in view.visible_ids(team):
		if view.team(id) == team:
			var _a: bool = out.push_back(id)
	return out


func sync_roster() -> void:
	for id: int in own_ids():
		var i: int = EntityId.slot(id)
		if roster.generation_of(i) != EntityId.gen(id):
			var _a: bool = roster.add(i, EntityId.gen(id), view.def_id(id), view.owner(id) & 0xFF, team)


func send(tick: int) -> void:
	sync_roster()
	var first: bool = messages == 0
	var t0: int = Time.get_ticks_usec()
	var out: Array[PackedByteArray] = sender.build(view, team, tick, slots)
	var _t: bool = build_us.push_back(float(Time.get_ticks_usec() - t0))
	for m: PackedByteArray in out:
		bytes += m.size()
		if first:
			full_bytes += m.size()
		messages += 1
		assert(state.receive(m))


## The rows the client reads that differ from what the server would write now; 0 = fully reconstructed.
func mismatches() -> int:
	var bad: int = 0
	for id: int in own_ids():
		var i: int = EntityId.slot(id)
		var kind: int = view.def_kind(id)
		if kind == NetSimView.K_SHIP or kind == NetSimView.K_GROUND:
			bad += _differs(TeamDetailWire.ORDERS, i, TeamDetailRows.order(view, id))
		elif kind == NetSimView.K_STRUCTURE:
			var d: int = view.def_id(id)
			if defs.factory[d] != 0:
				bad += _differs(TeamDetailWire.FACTORIES, i, TeamDetailRows.factory(view, id, defs, Callable()))
			if defs.pad[d] != 0:
				bad += _differs(TeamDetailWire.PADS, i, TeamDetailRows.pad(view, id))
			if defs.tower[d] != 0:
				bad += _differs(TeamDetailWire.SUPPLY, i, TeamDetailRows.supply(view, id))
	for s: int in slots:
		bad += 0 if state.player_row(s) == TeamDetailRows.player(view, s, view.player_state(s).team == team) else 1
	for k: int in sender.field_capacity.size():
		bad += 0 if state.field_byte(k) == TeamDetailRows.field(k, view.field_remaining(k), sender.field_capacity[k])[2] else 1
	return bad


func _differs(section: int, i: int, want: PackedByteArray) -> int:
	var got: PackedByteArray = state.row(section, i)
	if got.is_empty():
		got = TeamDetailRows.empty(section, i)
	return 0 if got == want else 1
