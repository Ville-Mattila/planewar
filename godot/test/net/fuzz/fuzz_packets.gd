class_name FuzzPackets extends RefCounted
## Test helper (NET-23): the valid packets FuzzSeeds builds from nothing but the codecs (no scene state).


## A delta and a FULL TEAM_DETAIL with a row in all six sections.
static func team_detail_packets() -> Array[PackedByteArray]:
	var w: TeamDetailWire = TeamDetailWire.new()
	w.tick = 40
	w.add(TeamDetailWire.FACTORIES, PackedByteArray([1, 0, 2, 0, 1, 3, 1, 1, 255, 128, 1, 2, 0, 1, 5, 2, 0, 7]))
	w.add(TeamDetailWire.ORDERS, PackedByteArray([2, 0, 0, 255, 0, 1, 0xFF, 0xFF, 5, 0, 1, 2, 3, 4, 5, 6]))
	w.add(TeamDetailWire.PADS, PackedByteArray([3, 0, 1, 0, 2, 2, 0, 4, 0]))
	w.add(TeamDetailWire.SUPPLY, PackedByteArray([5, 0, 102, 1]))
	w.add(TeamDetailWire.FIELDS, PackedByteArray([1, 0, 200]))
	w.add(TeamDetailWire.PLAYERS, PackedByteArray([0, 4, 3, 2, 0, 5, 0, 0, 0, 0x20, 0x03]))
	var out: Array[PackedByteArray] = TeamDetailCodec.encode(w)
	w.full = true
	out.append_array(TeamDetailCodec.encode(w))
	return out


## WELCOME for team 0, the team the seed SNAPSHOT / KEYFRAME packets are encoded for (own-team records carry ai_tag).
static func welcome() -> PackedByteArray:
	var w: WelcomeInfo = LinkRig.welcome()
	w.team = 0
	return SessionCodec.encode_welcome(w)


## A COMMAND of every wire kind (PILOT_INPUT never travels as one).
static func commands() -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	var q: int = Codec.quantize_pos(Sphere.from_lat_lon(0.3, 1.1, Sphere.PLANET_RADIUS + 50.0))
	for kind: int in CommandCodec.KIND_COUNT:
		if kind == Command.Kind.PILOT_INPUT:
			continue
		var w: PackedByteArray = PackedByteArray()
		match kind:
			Command.Kind.ORDER:
				var _r: int = w.resize(CommandCodec.order_wire_size(2, 2, false))
				w[3] = 2
				w.encode_u32(4, EntityId.make(2, 1))
				w.encode_u32(8, EntityId.make(3, 1))
				w[16] = 2
				w.encode_u64(17, q)
				w.encode_u64(25, q)
			Command.Kind.SET_RALLY:
				var _r: int = w.resize(CommandCodec.SET_RALLY_WIRE_BYTES)
				w.encode_u64(0, q)
			Command.Kind.TOGGLE_AUTO_REPLENISH:
				w = PackedByteArray([1, 0, 1, 2])
			_:
				for n: int in CommandCodec.DEBUG_SPAWN_BYTES + 1:
					var probe: PackedByteArray = PackedByteArray()
					var _r: int = probe.resize(n)
					if CommandCodec.decode_payload(kind, 1, probe) != null:
						w = probe
						break
		var head: PackedByteArray = PackedByteArray()
		var _h: int = head.resize(CommandCodec.HEADER_BYTES)
		head[0] = Protocol.COMMAND
		head.encode_u16(CommandCodec.OFF_SEQ, out.size() + 1)
		head[CommandCodec.OFF_KIND] = kind
		head.encode_u32(CommandCodec.OFF_TARGET, EntityId.make(2, 1))
		head.encode_u16(CommandCodec.OFF_LEN, w.size())
		head.append_array(w)
		out.append(head)
	return out


static func inputs() -> Array[PackedByteArray]:
	var ins: Array[PilotInput] = [PilotInput.new(), PilotInput.new(), PilotInput.new()]
	ins[1].thrust = 1.0
	ins[2].pitch = -0.5
	return [InputCodec.encode(5, 40, 38, ins, 3), InputCodec.encode(5, 43, 40, ins, 1)]


static func team_state() -> PackedByteArray:
	var w: TeamStateWire = TeamStateWire.new()
	w.tick = 40
	w.ore = 500
	w.flags = 5
	w.add_member(0, 3, 4)
	w.add_member(2, 1, 0)
	return TeamStateCodec.encode(w)


static func possess_ack() -> PossessAck:
	var a: PossessAck = PossessAck.new()
	a.entity = EntityId.make(0, 1)
	a.epoch = 1
	a.tick = 40
	a.p = Sphere.from_lat_lon(0.3, 1.1, Sphere.PLANET_RADIUS + 300.0)
	a.v = Vector3(50.0, 0.0, 0.0)
	a.fuel_s = 200
	a.hp = 100
	return a


## One EVENTS packet per four kinds, every kind once.
static func event_packets() -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = []
	var vals: PackedInt32Array = PackedInt32Array([1, 2, 1, 1, 1, 1, 1])
	var q: int = Codec.quantize_pos(Sphere.from_lat_lon(0.3, 1.1, Sphere.PLANET_RADIUS))
	var buf: PackedByteArray = PackedByteArray()
	var at: int = 0
	var n: int = 0
	for kind: int in EventCodec.KIND_COUNT:
		if not EventCodec.is_valid_kind(kind):
			continue
		if n == 0:
			var _r: int = buf.resize(128)
			at = EventCodec.write_header(buf, 40)
		at = EventCodec.write_event(buf, at, kind, vals, q)
		n += 1
		buf[5] = n
		if n == 4 or kind == EventCodec.KIND_COUNT - 1:
			out.append(buf.slice(0, at))
			n = 0
	return out


static func batch() -> PackedByteArray:
	var shots: ShotBuffer = ShotBuffer.new()
	shots.add_q(1, 0, 7, 3, -3)
	shots.add_q(2, 1, 8, -100, 100, 40)
	return ProjectileBatch.encode(40, shots, PackedInt32Array([1, 2]), 0, 2)
