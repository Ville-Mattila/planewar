class_name Prediction extends RefCounted
## Client-side prediction of the possessed unit (04 s5.2-s5.4; R0 C1-07, C2-04, A-44, A-119, A-164/A-165, A-178,
## A-186), one per ClientSession: the 04 s5.2 state machine and a 64-tick ring (PredictRing). `update` per 30 Hz tick
## reconciles the newest complete snapshot tick (PredictCorrect: an indistinguishable prediction is kept, else moved
## into the quantisation band and replayed; > HARD_SNAP_M or outside the ring is a hard snap), then predicts to the
## input tick (PredictStep: step 4 claim / latch / auto-dock + step_ship) and pushes the inputs to the InputSender.
## DOCKED (A-119) holds the parked pose until flags bit 2 clears and LAUNCHED arrived. A ground unit or structure is not
## predicted (`predicted`): only its inputs are sent, it is drawn from NetSimView. No Nodes, no signals (03 s11).

enum State { NONE, REQUESTED, PREDICTING, RELEASING, DEAD_HOLD, HANDING_OVER, FORCED_OUT, SUSPENDED }

const HARD_SNAP_M: float = 8.0              ## 04 s5.3
const REQUEST_TIMEOUT_TICKS: int = 60       ## REQUESTED -> NONE after 2 s without POSSESS_ACK
const DEAD_HOLD_TICKS: int = 45             ## 1.5 s camera hold on the wreck
const SUSPEND_GRACE_TICKS: int = 3600       ## 120 s reconnect grace (04 s5.5)

var state: int = State.NONE
var entity: int = 0                         ## the possessed EntityId (POSSESS_ACK)
var index: int = -1                         ## its roster index
var epoch: int = -1                         ## possession epoch every INPUT carries; -1 before the first ACK
var ack_tick: int = -1
var newest: int = -1                        ## newest predicted tick (the input tick)
var first_input_tick: int = -1              ## first tick with a pilot input (earlier ticks are the server's bridge)
var release_reason: int = -1                ## RELEASED.reason of the last release (HUD line on FORCED_OUT)
var release_pressed: bool = false           ## this update pushed a RELEASE edge: the session sends COMMAND(RELEASE)
var predicted: bool = false                 ## the acknowledged unit is a ship: ring, reconcile and render_state apply
var smooth: PredictSmooth = PredictSmooth.new()   ## render_state's blend and smoothing offset
var sender: InputSender = InputSender.new()
var ring: PredictRing = PredictRing.new()
var physics: PredictStep
var pilot: PredictPilot = PredictPilot.new()
var latch: PredictLatch = PredictLatch.new()
var docked: bool = false                    ## holding the parked pose (A-119)
var stats: PredictStats = PredictStats.new()   ## counters and the optional error record

var _view: NetSimView
var _decoder: SnapshotDecoder
var _timer: int = 0
var _req_seq: int = -1
var _st: ShipState = ShipState.new()
var _in: PilotInput = PilotInput.new()
var _stream: PredictStream = PredictStream.new()
var _held: bool = false                     # REQUESTED while the server still has our previous possession
var _anchor: int = -1                       # newest tick whose ring state is the server's (or consistent with it)
var _dirty: int = -1                        # oldest tick to replay from on the next flush, -1 none
var _dock_tick: int = -1
var _snapped: bool = false                  # a hard snap since the last flush: shown, not smoothed
var _launched: int = -1                     # tick of the newest own LAUNCHED event
var _pending: PossessAck = PossessAck.new() # an ACK that overtook its ENTITY_META, retried each update
var _pending_ticks: int = -1


func _init(view: NetSimView, decoder: SnapshotDecoder) -> void:
	_view = view
	_decoder = decoder
	physics = PredictStep.new(view)


func configure(content: ContentSet, terrain: Terrain) -> void:
	physics.configure(content, terrain)
	smooth.tick_ms = physics.dt * 1000.0


func set_doctrine(slot: int, doctrine: int) -> void:
	physics.set_doctrine(slot, doctrine)


## PREDICTING, RELEASING or HANDING_OVER: the client sends INPUT (and steps the unit when `predicted`).
func flying() -> bool:
	return state == State.PREDICTING or state == State.RELEASING or state == State.HANDING_OVER


## COMMAND(POSSESS) sent with sequence `seq` (camera transition starts). Switching from a flown unit stops predicting it.
func request(seq: int) -> void:
	if state != State.DEAD_HOLD and state != State.SUSPENDED:
		_held = flying() or (state == State.REQUESTED and _held)
		_go(State.REQUESTED)
		_req_seq = seq


func on_command_result(seq: int, code: int) -> void:
	if state == State.REQUESTED and seq == _req_seq and code != Protocol.ResultCode.ACCEPTED:
		_go(State.PREDICTING if _held else State.NONE)    # a refused switch: the held unit is still ours


func on_release_sent() -> void:
	if state == State.PREDICTING:
		_go(State.RELEASING)


func on_handover_sent() -> void:
	if state == State.PREDICTING:
		_go(State.HANDING_OVER)


func suspend() -> void:
	if flying() or (state == State.REQUESTED and _held):
		_go(State.SUSPENDED)


## POSSESS_ACK: seed the ring from the ack state at its tick, reset the input stream to the new epoch (stale-epoch inputs
## then die at the server's InputBuffer), start the landing record fresh (A-186.4). An ACK of an older epoch, a repeat of
## the current one while flying, or an entity that is no ship, ground unit or structure this content knows is dropped. An ACK whose entity has
## no ENTITY_META yet waits (retried by `update`) for up to REQUEST_TIMEOUT_TICKS.
func on_possess_ack(a: PossessAck) -> void:
	if epoch >= 0 and (PossessCodec.epoch_older(a.epoch, epoch) or (a.epoch == epoch and a.entity == entity and flying())):
		stats.stale_dropped += 1
		return
	var i: int = Roster.index_of_slot(EntityId.slot(a.entity))
	var r: Roster = _view.roster
	if i >= 0 and not r.has(i):
		if _pending_ticks < 0 or _pending.entity != a.entity or _pending.epoch != a.epoch:
			_pending.copy_from(a)
			_pending_ticks = 0
		return
	_pending_ticks = -1
	var ship: bool = i >= 0 and physics.bind(a.entity, r.def_of(i), r.owner_of(i), r.team_of(i))
	if i < 0 or not (ship or _view.defs.kind_of(r.def_of(i), i) in [NetSimView.K_GROUND, NetSimView.K_STRUCTURE]):
		stats.stale_dropped += 1
		return
	predicted = ship
	entity = a.entity
	index = i
	epoch = a.epoch
	ack_tick = a.tick
	sender.reset(epoch)
	if predicted:
		ring.seed(a, physics.def, physics.landing, _st)
	else:
		ring.clear()                            # nothing to step: `_step_tick` finds no state
	pilot.reset(a.tick, predicted and a.fuel_s == 0)   # no tank to run dry on a ground unit or structure
	latch.reset()
	newest = ack_tick
	first_input_tick = -1
	_anchor = ack_tick
	_dirty = -1
	docked = false
	_launched = -1
	_stream.reset()
	smooth.reset()
	_go(State.PREDICTING)


## RELEASED of the current epoch and entity; anything else is stale.
func on_released(released: int, rel_epoch: int, reason: int) -> void:
	var switching: bool = state == State.REQUESTED and _held
	if released != entity or rel_epoch != epoch or not (flying() or switching or state == State.SUSPENDED):
		stats.stale_dropped += 1
		return
	release_reason = reason
	if switching:
		_held = false                           # the old unit is gone; the request is still open
		return
	if reason == Protocol.ReleaseReason.DEATH:
		_go(State.DEAD_HOLD)
	elif reason == Protocol.ReleaseReason.PLAYER or reason == Protocol.ReleaseReason.HANDOVER \
			or reason == Protocol.ReleaseReason.DISCONNECT:
		_go(State.NONE)
	else:
		_go(State.FORCED_OUT)


## EVENTS the machine reads: DEATH of the own unit, LAUNCHED (docked hold), TETHERED to the own ship (A-165 latch).
func on_event(e: WireEvent) -> void:
	if index < 0 or e.v.size() < 2:
		return
	if e.kind == Protocol.EventKind.DEATH and e.v[0] == index:
		_held = false
		if flying():
			_go(State.DEAD_HOLD)
	elif e.kind == Protocol.EventKind.LAUNCHED and e.v[0] == index:
		_launched = maxi(_launched, e.tick)
	elif e.kind == Protocol.EventKind.TETHERED and e.v[1] == index and flying() and PredictLatch.edge(ring, e.tick):
		var k: int = e.tick & PredictRing.MASK
		latch.confirmed = true
		if latch.tick == e.tick and ring.claim[k] != 0:
			return                                  # the predicted claim, confirmed: nothing to replay
		ring.claim[k] = _view.id_at(e.v[0])
		latch.set_at(e.tick, ring, newest)
		_mark_dirty(e.tick)


func _go(s: int) -> void:
	state = s
	_timer = 0


func _timers() -> void:
	_timer += 1
	if state == State.REQUESTED and _timer > REQUEST_TIMEOUT_TICKS:
		_go(State.PREDICTING if _held else State.NONE)
	elif (state == State.DEAD_HOLD and _timer >= DEAD_HOLD_TICKS) \
			or (state == State.FORCED_OUT and _timer > 1) or (state == State.SUSPENDED and _timer > SUSPEND_GRACE_TICKS):
		_go(State.NONE)


## Once per 30 Hz tick, after the transport poll and NetSimView.sample: reconcile, then predict up to `target` (the
## clock's input tick, followed within +-1 tick so a drifting estimate never stutters the view). `input` is this tick's
## pilot input when `fresh`; catch-up ticks and ticks without a fresh input reuse the last one with the A-44 mask
## (BOOST / BRAKE kept, FLIP / DOCK / RELEASE / FIRE cleared). Returns the inputs pushed to `sender`.
func update(target: int, input: PilotInput, fresh: bool) -> int:
	release_pressed = false
	_timers()
	if _pending_ticks >= 0:
		_pending_ticks += 1
		if _pending_ticks > REQUEST_TIMEOUT_TICKS:
			_pending_ticks = -1
			stats.stale_dropped += 1
		else:
			on_possess_ack(_pending)
	if not flying() or newest < 0:
		return 0
	if predicted:
		pilot.intake(_decoder.pilot_tick, _decoder.pilot)
		physics.refresh()
		var s: int = _decoder.store.complete_tick
		if s > _anchor and s >= ack_tick:
			reconcile(s, _decoder.store.frame_at(s), index)
		_flush()
	if first_input_tick < 0:
		while newest + 1 < target and newest - ack_tick < PredictRing.SIZE - 2:
			_new_tick(newest + 1, null, false)
		first_input_tick = newest + 1
	var n: int = mini(clampi(newest + 1, target - 1, target + 1) - newest, PredictRing.SIZE - 2)
	for k: int in n:
		_new_tick(newest + 1, input if fresh and k == n - 1 else null, true)
	return maxi(n, 0)


## 04 s5.3 against the client's frame of tick `s` (the own entry at roster index `i`).
func reconcile(s: int, f: BaselineFrame, i: int) -> void:
	if f == null or i < 0 or f.present[i] == 0 or f.blip[i] != DeadReckon.BLIP_UNKNOWN or s < ack_tick:
		return
	stats.reconciles += 1
	if latch.tick >= 0 and not latch.confirmed and s >= latch.tick:
		_unclaim(s)                             # A-165: a snapshot at / after the edge tick without the pair (same poll) clears it
	var on_pad: bool = (f.flags[i] & Codec.FLAG_DOCKED) != 0
	if on_pad or docked:
		_hold(s, f, i, on_pad)
		return
	if s > newest or s <= newest - PredictRing.MASK or not ring.load_ship(s, _st):
		_snap(s, f, i)
		return
	var g: float = _decoder.gravity
	var err: float = PredictCorrect.server_pos(f, i, s, false, g, physics.dt).distance_to(_st.p)
	stats.record(s, err)
	if err > HARD_SNAP_M:
		_snap(s, f, i)
		return
	var fixed: int = PredictCorrect.correct(_st, f, i, s, false, g, physics.dt)
	if _decoder.pilot_tick == s:
		fixed |= pilot.fix(_st, physics.def, _decoder.pilot)
	_anchor = s
	if fixed != 0:
		stats.corrections += 1
		ring.save_ship(s, _st)
		_mark_dirty(s + 1)


## The predicted pose (PredictSmooth): ticks newest - 1 and newest blended by `alpha` (physics interpolation fraction,
## R0 C1-07) plus the smoothing offset. A reused scratch; null when not `predicted` (drawn from NetSimView then).
func render_state(alpha: float) -> ShipState:
	return smooth.render(ring, newest, alpha) if predicted else null


## Predicted state at the end of tick `t` into `out`; false when the ring does not hold it.
func state_at(t: int, out: ShipState) -> bool:
	return ring.load_ship(t, out)


## R0 A-178: flight_common.tow_turn_rate_mult when the newest pilot block stamped before `t` has TOWING, else 1.0.
func rate_mult_at(t: int) -> float:
	return physics.content.flight_common.tow_turn_rate_mult if pilot.towing_at(t) else 1.0


# One new tick: its input (`sent` false = a neutral gap tick, never sent; else `input`, or the masked reuse when null,
# pushed to the sender), then its first-time step.
func _new_tick(t: int, input: PilotInput, sent: bool) -> void:
	if not sent:
		PredictStep.neutral(_in)
		ring.set_input(t, _in, false)
	else:
		var q: PilotInput = _stream.push(sender, t, input, pilot.fuel_empty)
		ring.set_input(t, q, true)
		latch.note_input(t, q.buttons)
		if _stream.release_edge and state == State.PREDICTING:
			_go(State.RELEASING)
			release_pressed = true
	_step_tick(t, true)
	newest = t


# Step 4 + 5 of tick `t` from the ring state of t - 1. `first`: the tick's first prediction (its claim is taken here and
# kept for its replays).
func _step_tick(t: int, first: bool) -> void:
	if not ring.load_ship(t - 1, _st):
		return
	ring.input_of(t, _in)
	physics.pad_id = ring.load_landing(t - 1, physics.landing)
	if docked:
		_st.v = Vector3.ZERO
		_st.rates = Vector3.ZERO
	else:
		var k: int = t & PredictRing.MASK
		if first and ring.sent(t) and PredictLatch.edge(ring, t):
			ring.claim[k] = physics.claim(_st, pilot.towing_at(t))
			if ring.claim[k] != 0:
				stats.claims += 1
				latch.set_at(t, ring, t)
				latch.confirmed = false
		var acted: bool = physics.substitute(_st, _in, ring.claim[k] != 0 or latch.spent(t))
		physics.step(_st, _in, rate_mult_at(t), pilot.fuel_empty)
		if acted and first:
			stats.assist_ticks += 1
	ring.save_ship(t, _st)
	ring.save_landing(t, physics.landing, physics.pad_id)


func _mark_dirty(t: int) -> void:
	_dirty = t if _dirty < 0 else mini(_dirty, t)


# Replays the dirty range to the newest tick; the shift of the newest predicted position goes into the offset.
func _flush() -> void:
	if _dirty < 0:
		return
	var from: int = maxi(_dirty, _anchor + 1)
	_dirty = -1
	if from > newest or not ring.has(newest):
		return
	var old: Vector3 = ring.p[newest & PredictRing.MASK]
	_replay(from, newest)
	if _snapped:
		smooth.reset()
	else:
		smooth.absorb(ring.p[newest & PredictRing.MASK] - old)
	_snapped = false


func _replay(from: int, to: int) -> void:
	for t: int in range(from, to + 1):
		_step_tick(t, false)
		stats.replayed += 1


# The predicted claim of the latch's edge tick did not happen on the server: drop it and re-predict the edge tick up to
# snapshot tick `s` right away (with the assist the server ran), so the comparison at `s` sees the same history.
func _unclaim(s: int) -> void:
	var e: int = latch.tick
	latch.reset()
	stats.unclaimed += 1
	ring.claim[e & PredictRing.MASK] = 0
	if ring.has(e - 1) and s <= newest:
		_replay(maxi(e, _anchor + 1), s)
	_mark_dirty(s + 1)


func _snap(s: int, f: BaselineFrame, i: int) -> void:
	stats.hard_snaps += 1
	_snapped = true
	_reseed(s, f, i)


# Hard snap / launch / docked pose: the server's state at `s` (rates and timers kept when the ring holds s), then a
# replay. A tick outside the ring restarts the prediction there.
func _reseed(s: int, f: BaselineFrame, i: int) -> void:
	var had: bool = ring.load_ship(s, _st)
	if s > newest or s <= newest - PredictRing.MASK:
		var pad: int = ring.load_landing(newest, physics.landing)
		had = false
		newest = s
		ring.save_landing(s, physics.landing, pad)
	if not had:
		_st.rates = Vector3.ZERO
		_st.boost_time = -physics.def.boost_cooldown_s
		_st.flip_time = -physics.def.flip_cooldown_s
	_st.p = PredictCorrect.server_pos(f, i, s, false, _decoder.gravity, physics.dt)
	_st.v = PredictCorrect.server_vel(f, i, s, false, _decoder.gravity, physics.dt)
	if f.ori[i] != BaselineFrame.ORI_UNKNOWN:
		PredictCorrect.set_rot(_st, f.ori[i])
	if docked:
		_st.v = Vector3.ZERO
		_st.rates = Vector3.ZERO
	ring.save_ship(s, _st)
	_anchor = s
	_mark_dirty(s + 1)


# A-119: DOCKED holds the server's parked pose for every tick up to the newest; flags bit 2 clear and LAUNCHED arrived
# release it (reseed from the launch state, replay).
func _hold(s: int, f: BaselineFrame, i: int, on_pad: bool) -> void:
	if on_pad:
		if not docked:
			docked = true
			_dock_tick = s
		_reseed(s, f, i)
	elif _launched >= _dock_tick:
		docked = false
		_reseed(s, f, i)

