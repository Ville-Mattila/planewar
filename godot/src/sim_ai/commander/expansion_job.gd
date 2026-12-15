class_name ExpansionJob extends RefCounted
## The Expansion rule's Outpost pair after the hand-over (05 s7.5 "Expansion", s7.3 OB4; AI-25): an `order move` to the
## site, then, under presence, the `build outpost` there, exactly as a book pair (the host aims both at the resolved
## site, AI-55). Triggers: the book's time (R0 B.33 A-163: at the hand-over `capture` records the book's deferred
## Expansion pair, the first `order move` + `build outpost` to one site at or after the cursor whose two steps are still
## PENDING; its gate is read through `OpeningBook.when_of`, its token and unit classes through `token_of` / `classes_of`;
## no other unexecuted step is carried over), home fields below `expand_field_frac` (the contested field), and the Ice
## rule (the home-trap Outpost) and, after the first Outpost stands, the pole (AI-26, 05 s7.5: a second Outpost toward
## the map's pole once the team holds its half's fields; `wanted`'s `pole`). Each trigger fires once per slot. A job re-sends its move after `presence_retry_s`
## without presence, rests on `max_rejects` placements and is dropped at `expand_timeout_s`. S4: `write` / `read`.

enum Phase { IDLE, MOVE, PRESENCE }

const SRC_BOOK: int = 1             ## the book's deferred pair
const SRC_DEPLETED: int = 2         ## home fields below expand_field_frac
const SRC_TRAP: int = 4             ## the Ice rule's home-trap Outpost
const SRC_POLE: int = 8             ## AI-26: the second Outpost toward the pole
const BYTES: int = PlayerTable.SLOTS * 24   ## `write`'s size

var st_started: PackedInt32Array = PackedInt32Array()   ## jobs started, by slot (not S4)
var st_placed: PackedInt32Array = PackedInt32Array()    ## Outposts accepted, by slot (not S4)
var st_pole: PackedInt32Array = PackedInt32Array()      ## AI-26: of those, the pole Outposts (not S4)

var _p: EconomyParams
var _bp: BookParams
var _hz: int = 30
var _outpost: int = -1
var _tok_contested: SiteToken = SiteToken.parse("contested_field")
var _tok_trap: SiteToken = SiteToken.parse("outpost_site:home_trap")
var _tok_pole: SiteToken = SiteToken.parse("pole")
var _captured: PackedByteArray = PackedByteArray()
var _used: PackedByteArray = PackedByteArray()
var _phase: PackedByteArray = PackedByteArray()
var _src: PackedByteArray = PackedByteArray()
var _pair: PackedInt32Array = PackedInt32Array()
var _start: PackedInt32Array = PackedInt32Array()
var _moved: PackedInt32Array = PackedInt32Array()
var _k: PackedInt32Array = PackedInt32Array()
var _rejects: PackedInt32Array = PackedInt32Array()


func _init(params: EconomyParams, book: BookParams, outpost_def: int, tick_hz: int) -> void:
	_p = params
	_bp = book
	_outpost = outpost_def
	_hz = tick_hz
	var n: int = PlayerTable.SLOTS
	var _r: Array[int] = [_captured.resize(n), _used.resize(n), _phase.resize(n), _src.resize(n), _pair.resize(n),
			_start.resize(n), _moved.resize(n), _k.resize(n), _rejects.resize(n), st_started.resize(n), st_placed.resize(n), st_pole.resize(n)]
	st_started.fill(0)
	st_placed.fill(0)
	st_pole.fill(0)
	reset()


func reset() -> void:
	_captured.fill(0)
	_used.fill(0)
	_phase.fill(Phase.IDLE)
	_src.fill(0)
	_pair.fill(-1)
	_start.fill(0)
	_moved.fill(0)
	_k.fill(0)
	_rejects.fill(0)


## R0 B.33 A-163: the step index of `run`'s deferred Expansion pair (the first `order move` at or after the cursor whose
## next step is a `build outpost` to the same site, both PENDING); -1 when the book has none.
static func deferred_pair(run: BookRun, outpost_def: int) -> int:
	var b: OpeningBook = run.book
	for i: int in range(run.cursor, b.n_steps - 1):
		if b.kind_of(i) != OpeningBook.Do.ORDER or b.order_kind_of(i) != OrderSpec.Kind.MOVE:
			continue
		var j: int = i + 1
		if b.kind_of(j) != OpeningBook.Do.BUILD or b.def_of(j) != outpost_def or b.token_of(i) == null or b.token_of(j) == null:
			continue
		if b.token_of(i).src == b.token_of(j).src and run.outcome[i] == BookRun.PENDING and run.outcome[j] == BookRun.PENDING:
			return i
	return -1


## Once per slot, on its first think after the hand-over: records the deferred pair of `run` (or none).
func capture(slot: int, run: BookRun) -> void:
	if _captured[slot] != 0:
		return
	_captured[slot] = 1
	_pair[slot] = deferred_pair(run, _outpost)


## The deferred pair's `order move` step index captured for `slot` (-1 none or not captured yet).
func pair_of(slot: int) -> int:
	return _pair[slot]


func phase_of(slot: int) -> int:
	return _phase[slot]


func used(slot: int) -> int:
	return _used[slot]


## The trigger that wants a job now (SRC_BOOK: the captured pair's `when` holds in `ctx`; SRC_DEPLETED: `depleted`),
## then SRC_POLE when `pole` (the caller's gate: first Outpost, time, held fields) and it is unused; 0 when none or a job runs.
func wanted(slot: int, run: BookRun, ctx: BookContext, depleted: bool, pole: bool = false) -> int:
	if _phase[slot] != Phase.IDLE:
		return 0
	if _pair[slot] >= 0 and (_used[slot] & SRC_BOOK) == 0:
		var w: BookCondition = run.book.when_of(_pair[slot])
		ctx.affordable = true   # a move costs nothing (as OpeningBook._due); a move gate never reads presence
		ctx.presence = false
		if w.eval(ctx):
			return SRC_BOOK
	if depleted and (_used[slot] & SRC_DEPLETED) == 0:
		return SRC_DEPLETED
	if pole and (_used[slot] & SRC_POLE) == 0:
		return SRC_POLE
	return 0


## Starts a job for trigger `src` (used up, whatever the outcome).
func start(slot: int, src: int, tick: int) -> void:
	_used[slot] = _used[slot] | src
	_src[slot] = src
	_phase[slot] = Phase.MOVE
	_start[slot] = tick
	_moved[slot] = tick
	_k[slot] = 0
	_rejects[slot] = 0
	st_started[slot] += 1


## One step of `slot`'s job: EconomyManager.DONE when it issued a command, FUNDS when the Outpost waits for its cost.
func step(slot: int, tick: int, run: BookRun, host: BookHost) -> int:
	if _phase[slot] == Phase.IDLE:
		return EconomyManager.NONE
	if tick - _start[slot] > _p.expand_ticks:
		_phase[slot] = Phase.IDLE
		return EconomyManager.NONE
	var tok: SiteToken = _token(slot, run)
	_aim(host, slot)
	if _phase[slot] == Phase.MOVE:
		var o: int = host.order(OrderSpec.Kind.MOVE, _classes(slot, run), tok)
		if o == OpeningBook.Out.DONE:
			_phase[slot] = Phase.PRESENCE
			_moved[slot] = tick
			return EconomyManager.DONE
		_phase[slot] = Phase.IDLE if o == OpeningBook.Out.FAIL else Phase.MOVE
		if o == OpeningBook.Out.WAIT and _src[slot] == SRC_POLE:
			_start[slot] = tick   # the pole trip waits for a fuelled unit without running out its timeout
		return EconomyManager.NONE
	if not host.presence(tok, _outpost):
		if float(tick - _moved[slot]) >= _bp.presence_retry_s * float(_hz):
			_phase[slot] = Phase.MOVE
		return EconomyManager.NONE
	if not host.affordable(OpeningBook.Do.BUILD, _outpost, 1):
		return EconomyManager.FUNDS
	_aim(host, slot)
	return _verdict(slot, host, host.build(_outpost, tok, _k[slot], 0))


func _verdict(slot: int, host: BookHost, o: int) -> int:
	if o == OpeningBook.Out.DONE:
		_phase[slot] = Phase.IDLE
		st_placed[slot] += 1
		st_pole[slot] += 1 if _src[slot] == SRC_POLE else 0
		return EconomyManager.DONE
	if o == OpeningBook.Out.REJECT:
		_k[slot] = host.next_k
		_rejects[slot] += 1
		if _rejects[slot] >= _bp.max_rejects:
			_phase[slot] = Phase.IDLE
	elif o == OpeningBook.Out.FAIL:
		_phase[slot] = Phase.IDLE
	return EconomyManager.NONE


# AI-55: presence and the move aim at the Outpost's resolved site (candidate k, none issued).
func _aim(host: BookHost, slot: int) -> void:
	host.site_def = _outpost
	host.site_k = _k[slot]
	host.site_issued = 0
	host.pick_fuel01 = _p.pole_fuel01 if _src[slot] == SRC_POLE else 0.0


func _token(slot: int, run: BookRun) -> SiteToken:
	if _src[slot] == SRC_BOOK and _pair[slot] >= 0:
		return run.book.token_of(_pair[slot])
	if _src[slot] == SRC_POLE:
		return _tok_pole
	return _tok_trap if _src[slot] == SRC_TRAP else _tok_contested


func _classes(slot: int, run: BookRun) -> PackedInt32Array:
	if _src[slot] == SRC_BOOK and _pair[slot] >= 0:
		return run.book.classes_of(_pair[slot])
	return _p.expand_units


func write(b: StreamPeerBuffer) -> void:
	for s: int in PlayerTable.SLOTS:
		b.put_u8(_captured[s])
		b.put_u8(_used[s])
		b.put_u8(_phase[s])
		b.put_u8(_src[s])
		b.put_32(_pair[s])
		b.put_32(_start[s])
		b.put_32(_moved[s])
		b.put_32(_k[s])
		b.put_32(_rejects[s])


## False (state reset) when `b` holds fewer than BYTES or a phase is out of range.
func read(b: StreamPeerBuffer) -> bool:
	reset()
	if b.get_available_bytes() < BYTES:
		return false
	for s: int in PlayerTable.SLOTS:
		_captured[s] = b.get_u8()
		_used[s] = b.get_u8()
		_phase[s] = b.get_u8()
		_src[s] = b.get_u8()
		_pair[s] = b.get_32()
		_start[s] = b.get_32()
		_moved[s] = b.get_32()
		_k[s] = b.get_32()
		_rejects[s] = b.get_32()
		if _phase[s] > Phase.PRESENCE:
			reset()
			return false
	return true
