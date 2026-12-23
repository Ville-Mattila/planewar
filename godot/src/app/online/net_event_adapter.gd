class_name NetEventAdapter extends RefCounted
## APP-02: one decoded EVENTS entry (`WireEvent`, roster indices) back into the `SimEvent` the HUD, VFX, audio and alert
## drains read (EntityIds), by inverting the server's `EventRouter.SOURCES` field table. An entity reference outside the
## roster (0xFFFF or unknown) is 0. A kind scoped to one team carries the client's own team; an event with no wire position
## takes the sampled position of entity `a` (the sim sets one, the sfx drain plays there).


static func to_sim(w: WireEvent, view: NetSimView) -> SimEvent:
	var e: SimEvent = SimEvent.new()
	e.kind = w.kind as SimEvent.Kind
	e.tick = w.tick
	e.pos = w.pos
	if EventRouter.SCOPES[w.kind] == EventRouter.Scope.TEAM:
		e.team = view.team_id
	for i: int in EventCodec.field_count(w.kind):
		_put(e, EventRouter.SOURCES[w.kind * EventCodec.ROW + i], w.v[i], view)
	if e.pos == Vector3.ZERO and e.a != 0 and view.alive(e.a):
		e.pos = view.pos(e.a)
	return e


static func _put(e: SimEvent, src: int, value: int, view: NetSimView) -> void:
	match src:
		EventRouter.Src.REF_A:
			e.a = _id(view, value)
		EventRouter.Src.REF_B:
			e.b = _id(view, value)
		EventRouter.Src.RAW_A:
			e.a = value
		EventRouter.Src.RAW_B:
			e.b = value
		EventRouter.Src.X0, EventRouter.Src.X1, EventRouter.Src.X2, EventRouter.Src.X3, EventRouter.Src.X4:
			_extra(e, src - EventRouter.Src.X0, value)
		EventRouter.Src.XU16:
			_extra(e, 0, value & 0xFF)
			_extra(e, 1, value >> 8)
		EventRouter.Src.VALUE:
			e.value = float(value)
		EventRouter.Src.VALUE255:
			e.value = float(value) / NetSimView.BYTE_MAX
		EventRouter.Src.TEAM:
			e.team = value


static func _extra(e: SimEvent, at: int, value: int) -> void:
	if e.extra.size() <= at:
		var _r: int = e.extra.resize(at + 1)
	e.extra[at] = value


static func _id(view: NetSimView, index: int) -> int:
	return view.id_at(index) if index < Roster.CAPACITY and view.roster.has(index) else 0
