class_name CommandGovernor extends RefCounted
## The Commander's command gate (05 s7.8, AI-28; R0 C2-13): every `Command` a bot slot submits passes `admit` first.
## Per bot slot: (1) a token bucket: capacity `max_commands_per_think`, refill `max_commands_per_min` per minute (credit counted in
## tick x rate units, one command = 60 x tick_hz of them: integers, exact); (2) the promise itself, a sliding 60 s window that never
## holds more than `max_commands_per_min` admitted commands (the bucket alone would let a burst of its capacity ride on a full
## minute of refill: 22 for Easy); (3) the dedupe window: an ORDER / BUILD / SET_RALLY equal to one the sim ACCEPTED inside
## `dedupe_s` is dropped (PRODUCE and the toggles are exempt: repeating them is how a roster is queued); (4) the human-order
## lock: an ORDER that names a POSSESSED unit or a unit whose head order a human gave inside `human_order_lock_s` is dropped (05 s7.9).
## Priority (defence > economy > production > military > expansion) is the call order of the Commander's think: the managers
## spend the bucket in that order. State is S4 (`serialize`); no allocation after construction.

enum Verdict { PASS, DEDUPED, LOCKED, NO_TOKENS }

const FORMAT: int = 1
const SECONDS_PER_MIN: int = 60
const FNV_PRIME: int = 1099511628211
const ORDER_IDS_AT: int = 4        ## the ORDER payload: u8 kind, flags, haul_mode, count, then u32 ids

var st_pass: int = 0
var st_deduped: int = 0
var st_locked: int = 0
var st_no_tokens: int = 0

var _p: GovernorParams
var _unit: int = 0                       ## credit of one command: 60 x tick_hz
var _window: int = 0                     ## the sliding window in ticks
var _tier: PackedInt32Array = PackedInt32Array()      ## by slot: the configured tier (-1: none yet)
var _credit: PackedInt32Array = PackedInt32Array()
var _last: PackedInt32Array = PackedInt32Array()      ## by slot: tick of the last refill
var _w_head: PackedInt32Array = PackedInt32Array()    ## by slot: the window ring's oldest entry
var _w_n: PackedInt32Array = PackedInt32Array()
var _w_tick: PackedInt32Array = PackedInt32Array()    ## slot * stride + i: the admitted command's tick
var _d_head: PackedInt32Array = PackedInt32Array()
var _d_n: PackedInt32Array = PackedInt32Array()
var _d_tick: PackedInt32Array = PackedInt32Array()    ## the accepted command's tick ...
var _d_key: PackedInt64Array = PackedInt64Array()     ## ... and its key


func _init(params: GovernorParams) -> void:
	_p = params
	_unit = SECONDS_PER_MIN * params.tick_hz
	_window = _unit
	var n: int = PlayerTable.SLOTS
	var ring: int = n * params.max_rate
	var _r: Array[int] = [_tier.resize(n), _credit.resize(n), _last.resize(n), _w_head.resize(n), _w_n.resize(n),
			_d_head.resize(n), _d_n.resize(n), _w_tick.resize(ring), _d_tick.resize(ring), _d_key.resize(ring)]
	_tier.fill(-1)
	_credit.fill(0)
	_last.fill(0)
	_w_head.fill(0)
	_w_n.fill(0)
	_d_head.fill(0)
	_d_n.fill(0)
	_w_tick.fill(0)
	_d_tick.fill(0)
	_d_key.fill(0)


## Commands bot `slot` of `tier` may submit in the think at `tick`: the bucket's whole tokens, at most the tier's capacity and
## the room left in the sliding window. Call once per think before the managers run.
func grant(slot: int, tier: int, tick: int) -> int:
	_refill(slot, tier, tick)
	var tokens: int = MathX.floori_div(_credit[slot], _unit)
	return mini(mini(tokens, _p.cap_per_think[tier]), _p.rate_per_min[tier] - _w_n[slot])


## The verdict for `cmd` of bot `slot` at `tick`: PASS charges one token and records the command in the window; every other
## verdict leaves the state as it was. `view` answers the human-order lock.
func admit(slot: int, cmd: Command, tick: int, view: SimView) -> int:
	var tier: int = _tier[slot]
	if tier < 0:
		return Verdict.NO_TOKENS
	_refill(slot, tier, tick)
	if _credit[slot] < _unit or _w_n[slot] >= _p.rate_per_min[tier]:
		st_no_tokens += 1
		return Verdict.NO_TOKENS
	if cmd.kind == Command.Kind.ORDER and _held(slot, cmd, tick, view, _p.lock_ticks[tier]):
		st_locked += 1
		return Verdict.LOCKED
	if _dedupes(cmd) and _seen(slot, tier, key_of(cmd)):
		st_deduped += 1
		return Verdict.DEDUPED
	_credit[slot] -= _unit
	_push_window(slot, tier, tick)
	st_pass += 1
	return Verdict.PASS


## The sim ACCEPTED `cmd` (a PASS earlier this think): it joins the dedupe window.
func accepted(slot: int, cmd: Command, tick: int) -> void:
	if _dedupes(cmd) and _tier[slot] >= 0:
		var tier: int = _tier[slot]
		var base: int = slot * _p.max_rate
		var cap: int = _p.rate_per_min[tier]
		var at: int = (_d_head[slot] + _d_n[slot]) % cap
		if _d_n[slot] == cap:
			_d_head[slot] = (_d_head[slot] + 1) % cap
		else:
			_d_n[slot] += 1
		_d_tick[base + at] = tick
		_d_key[base + at] = key_of(cmd)


## The dedupe key of an equal command: (player, kind, target, payload) of `cmd`.
static func key_of(cmd: Command) -> int:
	var h: int = (cmd.player * 31 + cmd.kind) * FNV_PRIME + cmd.target
	for i: int in cmd.payload.size():
		h = (h ^ cmd.payload[i]) * FNV_PRIME   # FNV-1a over the payload: wraps at 64 bits, the same on every platform
	return h


## Forgets bot `slot` (it left, or its tier changes).
func reset(slot: int) -> void:
	_tier[slot] = -1
	_w_n[slot] = 0
	_d_n[slot] = 0


static func _dedupes(cmd: Command) -> bool:
	return cmd.kind == Command.Kind.ORDER or cmd.kind == Command.Kind.BUILD or cmd.kind == Command.Kind.SET_RALLY


# Brings the bucket of `slot` to `tick` (a tier change or a first sight starts it full) and drops the window entries that left it.
func _refill(slot: int, tier: int, tick: int) -> void:
	if _tier[slot] != tier:
		reset(slot)
		_tier[slot] = tier
		_credit[slot] = _p.cap_per_think[tier] * _unit
		_last[slot] = tick
	else:
		_credit[slot] = mini(_credit[slot] + (tick - _last[slot]) * _p.rate_per_min[tier], _p.cap_per_think[tier] * _unit)
		_last[slot] = tick
	var base: int = slot * _p.max_rate
	var cap: int = _p.rate_per_min[tier]
	while _w_n[slot] > 0 and tick - _w_tick[base + _w_head[slot]] >= _window:
		_w_head[slot] = (_w_head[slot] + 1) % cap
		_w_n[slot] -= 1
	while _d_n[slot] > 0 and tick - _d_tick[base + _d_head[slot]] >= _p.dedupe_ticks:
		_d_head[slot] = (_d_head[slot] + 1) % cap
		_d_n[slot] -= 1


func _push_window(slot: int, tier: int, tick: int) -> void:
	var cap: int = _p.rate_per_min[tier]
	_w_tick[slot * _p.max_rate + (_w_head[slot] + _w_n[slot]) % cap] = tick
	_w_n[slot] += 1


func _seen(slot: int, tier: int, key: int) -> bool:
	var base: int = slot * _p.max_rate
	var cap: int = _p.rate_per_min[tier]
	for i: int in _d_n[slot]:
		if _d_key[base + (_d_head[slot] + i) % cap] == key:
			return true
	return false


# A unit of `cmd` is POSSESSED, or its head order is a human's (another slot's) younger than the lock (05 s7.9).
func _held(slot: int, cmd: Command, tick: int, view: SimView, lock_ticks: int) -> bool:
	var n: int = cmd.payload.decode_u8(3) if cmd.payload.size() > ORDER_IDS_AT else 0
	for i: int in n:
		var id: int = cmd.payload.decode_u32(ORDER_IDS_AT + 4 * i)
		if view.possessor(id) != -1:
			return true
		var h: OrderSpec = view.order_head(id)
		if h != null and h.issuer != -1 and h.issuer != slot and tick - h.issue_tick < lock_ticks:
			return true
	return false


## S4 bytes: the configured slots' buckets, windows and dedupe rings (empty bytes when no slot is configured).
func serialize() -> PackedByteArray:
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.put_u8(FORMAT)
	var n: int = 0
	for s: int in _tier.size():
		n += 1 if _tier[s] >= 0 else 0
	b.put_u8(n)
	for s: int in _tier.size():
		if _tier[s] < 0:
			continue
		b.put_u8(s)
		b.put_u8(_tier[s])
		b.put_32(_credit[s])
		b.put_32(_last[s])
		b.put_u32(_w_n[s])
		var base: int = s * _p.max_rate
		var cap: int = _p.rate_per_min[_tier[s]]
		for i: int in _w_n[s]:
			b.put_32(_w_tick[base + (_w_head[s] + i) % cap])
		b.put_u32(_d_n[s])
		for j: int in _d_n[s]:
			b.put_32(_d_tick[base + (_d_head[s] + j) % cap])
			b.put_64(_d_key[base + (_d_head[s] + j) % cap])
	b.put_32(st_pass)
	b.put_32(st_deduped)
	b.put_32(st_locked)
	b.put_32(st_no_tokens)
	return b.data_array


## Restores `serialize` bytes; false (everything reset) for bytes that are malformed or of another FORMAT. Empty bytes reset.
func deserialize(bytes: PackedByteArray) -> bool:
	for s: int in _tier.size():
		reset(s)
	st_pass = 0
	st_deduped = 0
	st_locked = 0
	st_no_tokens = 0
	if bytes.is_empty():
		return true
	var b: StreamPeerBuffer = StreamPeerBuffer.new()
	b.data_array = bytes
	if b.get_available_bytes() < 2 or b.get_u8() != FORMAT:
		return false
	var n: int = b.get_u8()
	for _k: int in n:
		if not _read_slot(b):
			return _drop()
	if b.get_available_bytes() != 16:
		return _drop()
	st_pass = b.get_32()
	st_deduped = b.get_32()
	st_locked = b.get_32()
	st_no_tokens = b.get_32()
	return true


func _read_slot(b: StreamPeerBuffer) -> bool:
	if b.get_available_bytes() < 14:
		return false
	var s: int = b.get_u8()
	var tier: int = b.get_u8()
	if s >= _tier.size() or tier >= _p.rate_per_min.size() or _tier[s] >= 0:
		return false
	_tier[s] = tier
	_credit[s] = b.get_32()
	_last[s] = b.get_32()
	var cap: int = _p.rate_per_min[tier]
	var base: int = s * _p.max_rate
	var nw: int = b.get_u32()
	if nw > cap or b.get_available_bytes() < 4 * nw + 4:
		return false
	for i: int in nw:
		_w_tick[base + i] = b.get_32()
	_w_head[s] = 0
	_w_n[s] = nw
	var nd: int = b.get_u32()
	if nd > cap or b.get_available_bytes() < 12 * nd:
		return false
	for j: int in nd:
		_d_tick[base + j] = b.get_32()
		_d_key[base + j] = b.get_64()
	_d_head[s] = 0
	_d_n[s] = nd
	return true


func _drop() -> bool:
	for s: int in _tier.size():
		reset(s)
	return false
