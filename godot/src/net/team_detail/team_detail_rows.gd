class_name TeamDetailRows
## The TEAM_DETAIL entry writers (04 s3.7) over a `SimView`: the server half of `TeamDetailSender`. Static. An entry is
## the row's exact wire bytes; an entity row whose values are all defaults equals `empty(section, index)`.

const EMPTY_BYTES: PackedInt32Array = [6, 8, 5, 4]    ## factories, orders, pads, supply


## The "nothing to show" row of entity `index` in `section` (factories, orders, pads, supply).
static func empty(section: int, index: int) -> PackedByteArray:
	var b: PackedByteArray = PackedByteArray()
	var _r: int = b.resize(EMPTY_BYTES[section])          # zero filled
	b.encode_u16(0, index)
	if section == TeamDetailWire.ORDERS:
		b[2] = TeamDetailCodec.NO_KIND
		b[3] = TeamDetailCodec.NO_KIND
		b[4] = TeamDetailCodec.NO_KIND
		b.encode_u16(6, TeamDetailCodec.NO_INDEX)
	elif section == TeamDetailWire.PADS:
		b.encode_u16(2, TeamDetailCodec.NO_INDEX)
	return b


## queue: (def u16, owner_slot u8) head first; progress01, replenish_on, targets (def u16, count u8).
static func factory(view: SimView, id: int, defs: NetDefs, queuer: Callable) -> PackedByteArray:
	var queue: PackedInt32Array = view.production_queue(id)
	var n: int = mini(queue.size(), TeamDetailCodec.QUEUE_MAX)
	var b: PackedByteArray = _u16(EntityId.slot(id))
	var _a: bool = b.push_back(n)
	for k: int in n:
		b.append_array(_u16(queue[k]))
		var who: int = view.owner(id)
		if queuer.is_valid():
			who = queuer.call(id, k)
		_a = b.push_back(who if who >= 0 and who < TeamDetailCodec.SLOTS else TeamDetailCodec.NO_KIND)
	_a = b.push_back(_byte01(view.production_progress01(id)))
	var targets: PackedByteArray = PackedByteArray()
	var owner: int = view.owner(id)
	var count: int = 0
	for d: int in defs.unit_defs:
		var t: int = view.auto_replenish_target(owner, d)
		if t > 0 and count < TeamDetailCodec.REPLENISH_MAX:
			targets.append_array(_u16(d))
			var _t: bool = targets.push_back(mini(t, 255))
			count += 1
	_a = b.push_back(1 if count > 0 else 0)
	_a = b.push_back(count)
	b.append_array(targets)
	return b


## Head / pending kind, issuer, HAS_POINT, target roster index and the head's point (vec3q).
static func order(view: SimView, id: int) -> PackedByteArray:
	var head: OrderSpec = view.order_head(id)
	var kind: int = TeamDetailCodec.NO_KIND
	var target: int = TeamDetailCodec.NO_INDEX
	var issuer: int = TeamDetailCodec.NO_KIND
	var point: Vector3 = Vector3.ZERO
	if head != null:                            # read out before pending_order: a view may reuse one OrderSpec
		kind = head.kind
		point = head.point
		var t: int = head.target
		if t > 0 and not EntityId.is_projectile(t) and view.alive(t) and view.visible_to(view.team(id), t):
			target = EntityId.slot(t)
		var who: int = view.order_issuer(id)
		if who >= 0 and who < TeamDetailCodec.SLOTS:
			issuer = who
	var pend: OrderSpec = view.pending_order(id)
	var pkind: int = pend.kind if pend != null else TeamDetailCodec.NO_KIND
	var flags: int = TeamDetailCodec.ORDER_HAS_POINT if point != Vector3.ZERO else 0
	var b: PackedByteArray = _u16(EntityId.slot(id))
	var _a: bool = b.push_back(kind)
	_a = b.push_back(pkind)
	_a = b.push_back(issuer)
	_a = b.push_back(flags)
	b.append_array(_u16(target))
	if flags != 0:
		var at: int = b.size()
		var _r: int = b.resize(at + Codec.POS_BYTES)
		var _w: int = Codec.write_pos(b, at, Codec.quantize_pos(point))
	return b


## Occupant and waiting queue (roster indices).
static func pad(view: SimView, id: int) -> PackedByteArray:
	var b: PackedByteArray = _u16(EntityId.slot(id))
	var occ: int = view.pad_occupant(id)
	b.append_array(_u16(EntityId.slot(occ) if occ > 0 else TeamDetailCodec.NO_INDEX))
	var queue: PackedInt32Array = view.pad_queue(id)
	var n: int = mini(queue.size(), TeamDetailCodec.PAD_QUEUE_MAX)
	var _a: bool = b.push_back(n)
	for k: int in n:
		b.append_array(_u16(EntityId.slot(queue[k])))
	return b


## supply01 u8, flags u8 (SUPPLIED: not readable from a SimView, 0).
static func supply(view: SimView, id: int) -> PackedByteArray:
	var b: PackedByteArray = _u16(EntityId.slot(id))
	var _a: bool = b.push_back(_byte01(view.supply01(id)))
	_a = b.push_back(0)
	return b


static func field(node: int, remaining: int, capacity: int) -> PackedByteArray:
	var b: PackedByteArray = _u16(node)
	var _a: bool = b.push_back(_byte01(float(remaining) / float(capacity) if capacity > 0 else 0.0))
	return b


## Scores for every slot; the early-share amount for a member of the receiving team only (GD-47; clamped below the
## 0xFFFF "none").
static func player(view: SimView, slot: int, member: bool) -> PackedByteArray:
	var b: PackedByteArray = PackedByteArray()
	var _r: int = b.resize(TeamDetailCodec.PLAYER_BYTES)
	var score: Vector2i = view.player_score(slot)
	b[0] = slot
	b.encode_u32(1, clampi(score.x, 0, 0x7FFFFFFF))
	b.encode_u32(5, clampi(score.y, 0, 0x7FFFFFFF))
	var early: int = TeamDetailCodec.EARLY_NONE
	var ps: PlayerStateView = view.player_state(slot) if member else null
	if ps != null and ps.early_spend_left_ore >= 0:
		early = mini(ps.early_spend_left_ore, TeamDetailCodec.EARLY_NONE - 1)
	b.encode_u16(9, early)
	return b


static func _byte01(v: float) -> int:
	return clampi(roundi(v * 255.0), 0, 255)


static func _u16(v: int) -> PackedByteArray:
	var b: PackedByteArray = PackedByteArray()
	var _r: int = b.resize(2)
	b.encode_u16(0, v)
	return b
