class_name ProtocolValidator extends RefCounted
## 04 s11.3 `ProtocolValidator` (R0 C2-12; renamed from CommandValidator to avoid the sim's class): runs before
## `SimWorld.apply_command` and catches protocol-level abuse. `check` returns a `CommandResult.Code`; ACCEPTED means "hand it to
## the sim". After each call `strikes` (0 or 1, to add to the link's journal) and `detail` describe the verdict. Game-rule
## legality (placement via `Build.can_place`, cost, caps, tech, the early share lock) stays in the sim: a BUILD that passes
## here is answered by `apply_command` with REJECTED_PLACEMENT and the `Build.Reject` in `CommandResult.reject`, never a strike.
## Reads the world only through SimView, plus the production side table (queue owners) and the defs.

const TICK_PAST: int = 90                   ## V-ANY: cmd.tick in [server_tick - 90, server_tick + 30]
const TICK_FUTURE: int = 30
const PAYLOAD_MAX: int = 256
const BUILD_BYTES: int = 7
const SLOTS: int = 8
const STALE: int = -2                       ## _req_pilot marker of a request the sim cleared
const NO_ENTITY: int = EntityId.NULL_ID
const POLICY_OFF: StringName = &"off"
const POLICY_ECONOMY: StringName = &"economy"
const PROFILE_CARETAKER: int = 1              ## SET_ADJUTANT.profile values (05 s8)
const PROFILE_ECONOMY: int = 2

## Set by the match config (NET-22); defaults are the most permissive so the sim's own rules stay the final word.
var adjutant_policy: StringName = &"full"   ## V-ADJ: off | economy (pvp_*: profile 2 only) | full
var ranked: bool = false                    ## V-ADJ: the ranked ladder allows no Adjutant
var auto_economy_slots: int = 0             ## V-ADJ: bit per slot whose lobby carries the "Auto economy" tag (`set_auto_economy`)
var debug_commands: bool = false            ## V-DBG: rules.debug_commands
var ghosts: GhostMemory
var order_rules: OrderRules
var strikes: int = 0                        ## strikes of the latest check
var detail: int = 0                         ## CommandResult.reject-style detail of the latest check (0)
var checked: int = 0
var rejected: int = 0
var struck: int = 0

var _view: SimView
var _world: SimWorld
var _content: ContentSet
var _hz: int
var _queue_max: int
var _ttl_ticks: int
var _uplink_alt_m: float
var _req_from: Dictionary[int, int] = {}              ## EntityId -> requesting slot (V-REQ)
var _req_tick: Dictionary[int, int] = {}              ## EntityId -> tick the request was filed
var _req_pilot: Dictionary[int, int] = {}             ## EntityId -> the pilot asked at that time
var _spec: OrderSpec = OrderSpec.new()
var _ids: PackedInt32Array = PackedInt32Array()
var _input_seen: Dictionary[int, int] = {}


func _init(world: SimWorld, content: ContentSet) -> void:
	_world = world
	_view = world.view()
	_content = content
	_hz = maxi(content.rules.tick_hz, 1)
	_queue_max = content.economy.queue_max
	_ttl_ticks = content.rules.request_ttl_s * _hz
	_uplink_alt_m = Sphere.CEILING_HARD - float(content.rules.uplink_margin_m)
	debug_commands = content.rules.debug_commands
	order_rules = OrderRules.from_def(content.order_rules)
	order_rules.bind(content.ships, content.ground_units, content.structures)
	ghosts = GhostMemory.new(order_rules.ghost_timeout_s, _hz)


## Verdict for `cmd` from the link seated at `slot` / `team`, `server_tick` = the sim tick, `phase` = Protocol.SessionPhase,
## `local` = an offline direct link (V-DBG). Commands that are not struck here may still be rejected by the sim.
func check(cmd: Command, slot: int, team: int, server_tick: int, phase: int, local: bool = false) -> int:
	strikes = 0
	detail = 0
	checked += 1
	var code: int = _route(cmd, slot, team, server_tick, phase, local)
	if code != CommandResult.Code.ACCEPTED:
		rejected += 1
	struck += strikes
	return code


## Strikes to add for INPUT packets the connection's `InputBuffer` rejected (V-INP: one per 100 bad packets; reserved bytes
## 5-6, tick_lo, epoch and size faults all count). Monotonic per connection key (`ServerPeer.key`, so a reconnect that
## reuses a slot starts clean); call once per tick per peer.
func input_strikes(conn_key: int, buffer: InputBuffer) -> int:
	var seen: int = _input_seen.get(conn_key, 0)
	var fresh: int = maxi(buffer.strikes - seen, 0)
	_input_seen[conn_key] = buffer.strikes
	struck += fresh
	return fresh


## A connection is gone: drops its V-INP counter.
func forget_connection(conn_key: int) -> void:
	var _e: bool = _input_seen.erase(conn_key)


## Once per tick: samples what each team sees for the ghost rule of V-ORD.
func observe(server_tick: int, teams: PackedInt32Array) -> void:
	ghosts.observe(_view, teams, server_tick)
	_prune_requests(server_tick)


func _route(cmd: Command, slot: int, team: int, tick: int, phase: int, local: bool) -> int:
	if phase != Protocol.SessionPhase.PLAYING:
		return CommandResult.Code.REJECTED_PHASE                        # no strike
	if cmd.player != slot or cmd.kind == Command.Kind.PILOT_INPUT or cmd.payload.size() > PAYLOAD_MAX \
			or cmd.tick < tick - TICK_PAST or cmd.tick > tick + TICK_FUTURE:
		return _strike(CommandResult.Code.REJECTED_MALFORMED)           # V-ANY
	match cmd.kind:
		Command.Kind.ORDER:
			return _order(cmd, team, tick)
		Command.Kind.BUILD:
			return _build(cmd)
		Command.Kind.CANCEL_BUILD, Command.Kind.CANCEL_PRODUCE, Command.Kind.SET_RALLY, Command.Kind.TOGGLE_AUTO_REPLENISH:
			return _own(cmd, slot, team)
		Command.Kind.PRODUCE:
			return _produce(cmd, team)
		Command.Kind.POSSESS, Command.Kind.RELEASE:
			return _possess(cmd, slot, team)
		Command.Kind.REQUEST_POSSESS, Command.Kind.HANDOVER:
			return _request(cmd, slot, team, tick)
		Command.Kind.SURRENDER:
			return _surrender(cmd, slot)
		Command.Kind.SET_ADJUTANT:
			return _adjutant(cmd, slot)
		Command.Kind.DEBUG_SPAWN, Command.Kind.DEBUG_SET:
			if debug_commands and local:
				return CommandResult.Code.ACCEPTED
			return _strike(CommandResult.Code.REJECTED_NO_RIGHTS) if not local else CommandResult.Code.REJECTED_NO_RIGHTS
	return _strike(CommandResult.Code.REJECTED_MALFORMED)


func _strike(code: int) -> int:
	strikes = 1
	return code


## V-OWN: team-shared factory settings; owner-only cancel (R0 C3-08).
func _own(cmd: Command, slot: int, team: int) -> int:
	var t: int = cmd.target
	if not _view.alive(t) or EntityId.is_wreck(t):
		return CommandResult.Code.REJECTED_DEAD
	if _view.team(t) != team:
		return _strike(CommandResult.Code.REJECTED_NOT_OWNER)           # foreign-team target: abuse
	if _view.def_kind(t) != EntityStore.K_STRUCTURE:
		return CommandResult.Code.REJECTED_MALFORMED
	if cmd.kind != Command.Kind.CANCEL_BUILD and cmd.kind != Command.Kind.CANCEL_PRODUCE:
		return CommandResult.Code.ACCEPTED
	var owner: int = _view.owner(t)
	if cmd.kind == Command.Kind.CANCEL_PRODUCE:
		owner = -1
		var prod: Production = _world.economy().production if _world.economy() != null else null
		if prod != null and cmd.payload.size() == 1:
			owner = prod.queuer(EntityId.slot(t), cmd.payload[0])
		if owner < 0:
			return CommandResult.Code.REJECTED_DEAD                     # no such queue item
	if owner == slot or _delegable(owner):
		return CommandResult.Code.ACCEPTED
	return CommandResult.Code.REJECTED_NOT_OWNER                        # a connected teammate's item: no strike


## R0 C3-08: a teammate may cancel when the owner is disconnected, eliminated or a bot.
func _delegable(owner: int) -> bool:
	var ps: PlayerStateView = _view.player_state(owner) if owner >= 0 and owner < SLOTS else null
	return ps == null or ps.unknown or not ps.connected or ps.eliminated or ps.kind == PlayerTable.KIND_BOT


## V-ORD (layout of 04 s2.5, class rules from order_rules.json, same team, altitude band, ATTACK visibility or ghost).
func _order(cmd: Command, team: int, tick: int) -> int:
	if cmd.target != 0 or not CommandPayload.read_order(cmd, _spec, _ids):
		return _strike(CommandResult.Code.REJECTED_MALFORMED)
	for id: int in _ids:
		if not _view.alive(id) or EntityId.is_wreck(id):
			return CommandResult.Code.REJECTED_INVALID_ORDER            # died this tick: UI race
		if _view.team(id) != team:
			return _strike(CommandResult.Code.REJECTED_INVALID_ORDER)   # foreign unit
		var v: OrderRules.Verdict = order_rules.validate(_spec, _view.def_id(id), true)
		if v != OrderRules.Verdict.OK:
			return _strike(CommandResult.Code.REJECTED_MALFORMED if OrderRules.malformed(v) else CommandResult.Code.REJECTED_INVALID_ORDER)
	if not _points_in_band():
		return _strike(CommandResult.Code.REJECTED_INVALID_ORDER)
	if _spec.kind == OrderSpec.Kind.ATTACK and not _attackable(_spec.target, team, tick):
		return CommandResult.Code.REJECTED_INVALID_ORDER                # stale ghost or hidden: no strike
	return CommandResult.Code.ACCEPTED


func _points_in_band() -> bool:
	var lo: float = Sphere.PLANET_RADIUS + Sphere.RELIEF_MIN
	var hi: float = Sphere.PLANET_RADIUS + Sphere.CEILING_HARD
	if _spec.kind == OrderSpec.Kind.PATROL:
		for p: Vector3 in _spec.points:
			if not _in_band(p, lo, hi):
				return false
		return true
	return _spec.point == Vector3.ZERO or _in_band(_spec.point, lo, hi)


static func _in_band(p: Vector3, lo: float, hi: float) -> bool:
	var r: float = p.length()
	return p.is_finite() and r >= lo and r <= hi


func _attackable(target: int, team: int, tick: int) -> bool:
	if not _view.alive(target):
		return false
	return _view.visible_to(team, target) or ghosts.is_fresh(team, target, tick)


## V-BLD: layout only; Build.can_place runs inside apply_command and carries the Build.Reject detail.
func _build(cmd: Command) -> int:
	if cmd.payload.size() != BUILD_BYTES:
		return _strike(CommandResult.Code.REJECTED_MALFORMED)
	var d: int = CommandPayload.u16_at(cmd, 0) - DefRanges.STRUCTURE_BASE
	var ok: bool = d >= 0 and d < _content.structures.size() and _content.structures[d].buildable \
			and CommandPayload.u32_at(cmd, 2) < 6 * Sphere.GRID_BUILD * Sphere.GRID_BUILD and CommandPayload.u8_at(cmd, 6) <= 3
	return CommandResult.Code.ACCEPTED if ok else _strike(CommandResult.Code.REJECTED_MALFORMED)


## V-PRD: a finished factory of the team that makes the def; count 1-queue_max; queue length after adding <= queue_max.
func _produce(cmd: Command, team: int) -> int:
	var t: int = cmd.target
	var prod: Production = _world.economy().production if _world.economy() != null else null
	var n: int = CommandPayload.u8_at(cmd, 2)
	if cmd.payload.size() != 3 or n < 1 or n > _queue_max:
		return CommandResult.Code.REJECTED_INVALID_ORDER
	if prod == null or not _view.alive(t) or _view.team(t) != team or _view.def_kind(t) != EntityStore.K_STRUCTURE:
		return CommandResult.Code.REJECTED_INVALID_ORDER
	if not prod.can_make(_view.def_id(t), CommandPayload.u16_at(cmd, 0)):
		return CommandResult.Code.REJECTED_INVALID_ORDER
	if prod.length(EntityId.slot(t)) + n > _queue_max:
		return CommandResult.Code.REJECTED_INVALID_ORDER
	return CommandResult.Code.ACCEPTED


## V-POS: alive, same team, not possessed by another, altitude below the uplink margin; RELEASE only of one's own unit.
## Possessable class and spectator status stay with the sim (`ControlMachine.check_possess`).
func _possess(cmd: Command, slot: int, team: int) -> int:
	var t: int = cmd.target
	if cmd.kind == Command.Kind.RELEASE:
		var ps: PlayerStateView = _view.player_state(slot)
		var cur: int = ps.possessed if ps != null else 0
		if cur == 0 or not _view.alive(cur):
			return CommandResult.Code.REJECTED_DEAD
		return CommandResult.Code.ACCEPTED if t == 0 or t == cur else CommandResult.Code.REJECTED_NOT_OWNER
	if not _view.alive(t) or EntityId.is_wreck(t):
		return CommandResult.Code.REJECTED_DEAD
	if _view.team(t) != team:
		return _strike(CommandResult.Code.REJECTED_NOT_POSSESSABLE)     # an enemy target
	var who: int = _view.possessor(t)
	if who >= 0 and who != slot:
		return CommandResult.Code.REJECTED_ALREADY_POSSESSED
	if _view.pos(t).length() - Sphere.PLANET_RADIUS >= _uplink_alt_m:
		return CommandResult.Code.REJECTED_UPLINK
	return CommandResult.Code.ACCEPTED


## V-REQ: a request must target a teammate's possessed unit (an enemy or foreign target is NO_RIGHTS, no strike); a hand-over
## needs `to_slot`'s request <= request_ttl_s old. Requests are recorded only once the sim accepted them (`on_accepted`), and a
## record dies with its entity or its pilot, so the table cannot drift from the sim's: only a hand-over to a slot that has
## never had an accepted request on this entity is "forged".
func _request(cmd: Command, slot: int, team: int, tick: int) -> int:
	var t: int = cmd.target
	if not _view.alive(t) or EntityId.is_wreck(t):
		return CommandResult.Code.REJECTED_DEAD
	if _view.team(t) != team:
		return CommandResult.Code.REJECTED_NO_RIGHTS
	var who: int = _view.possessor(t)
	if cmd.kind == Command.Kind.REQUEST_POSSESS:
		return CommandResult.Code.REJECTED_NO_RIGHTS if who < 0 or who == slot else CommandResult.Code.ACCEPTED
	if cmd.payload.size() != 1 or who != slot:
		return CommandResult.Code.REJECTED_NO_RIGHTS
	var to: int = cmd.payload[0]
	var ps: PlayerStateView = _view.player_state(to) if to < SLOTS else null
	if ps == null or ps.unknown or not ps.connected or ps.team != team:
		return CommandResult.Code.REJECTED_NO_RIGHTS
	if not _req_from.has(t):
		return _strike(CommandResult.Code.REJECTED_NO_RIGHTS)           # forged: nobody ever asked
	if _req_from[t] != to:
		return _strike(CommandResult.Code.REJECTED_NO_RIGHTS)
	if _req_pilot[t] != who or tick - _req_tick[t] > _ttl_ticks:
		return CommandResult.Code.REJECTED_NO_RIGHTS                    # stale (expired or the pilot changed): a race
	return CommandResult.Code.ACCEPTED


## Call after `SimWorld.apply_command` accepted `cmd`: files a REQUEST_POSSESS and clears the record of an accepted
## HANDOVER / POSSESS / RELEASE on that entity.
func on_accepted(cmd: Command, server_tick: int) -> void:
	var t: int = cmd.target
	if cmd.kind == Command.Kind.REQUEST_POSSESS:
		_req_from[t] = cmd.player
		_req_tick[t] = server_tick
		_req_pilot[t] = _view.possessor(t)
	elif cmd.kind == Command.Kind.RELEASE:
		for e: int in _req_pilot.keys():                              # RELEASE names no entity: every unit this slot piloted
			if _req_pilot[e] == cmd.player:
				_req_pilot[e] = STALE
	elif (cmd.kind == Command.Kind.HANDOVER or cmd.kind == Command.Kind.POSSESS) and _req_pilot.has(t):
		_req_pilot[t] = STALE                                         # a tombstone: a late hand-over is a race, not forged


func _forget_request(t: int) -> void:
	var _a: bool = _req_from.erase(t)
	var _b: bool = _req_tick.erase(t)
	var _c: bool = _req_pilot.erase(t)


## Drops request records of dead entities, expired requests and entities whose pilot changed (release, death, hand-over).
func _prune_requests(server_tick: int) -> void:
	for t: int in _req_from.keys():
		if not _view.alive(t) or _view.possessor(t) != _req_pilot[t] or server_tick - _req_tick[t] > _ttl_ticks:
			_forget_request(t)


## V-TEAM: a connected human, not before surrender_min_s (180 s in 1v1). The vote itself is the sim's (MatchJudge).
func _surrender(cmd: Command, slot: int) -> int:
	if cmd.target != 0 or not cmd.payload.is_empty():
		return _strike(CommandResult.Code.REJECTED_MALFORMED)
	var ps: PlayerStateView = _view.player_state(slot)
	if ps == null or ps.kind != PlayerTable.KIND_HUMAN or not ps.connected:
		return CommandResult.Code.REJECTED_NO_RIGHTS
	var mr: MatchRulesDef = _content.match_rules
	var need_s: float = mr.surrender_min_s_1v1 if _one_v_one() else mr.surrender_min_s
	return CommandResult.Code.ACCEPTED if _view.match_clock_s() >= need_s else CommandResult.Code.REJECTED_PHASE


## Exactly two seated players (humans or bots): the 1v1 surrender minimum applies.
func _one_v_one() -> bool:
	var count: int = 0
	for s: int in SLOTS:
		var ps: PlayerStateView = _view.player_state(s)
		if ps != null and not ps.unknown and ps.kind != PlayerTable.KIND_OPEN:
			count += 1
	return count == 2


## V-ADJ (R0 O-6): the lobby tag of `slot`; under the `economy` policy (pvp_*) only a tagged slot may enable profile 2.
func set_auto_economy(slot: int, on: bool) -> void:
	if slot >= 0 and slot < SLOTS:
		auto_economy_slots = (auto_economy_slots | (1 << slot)) if on else (auto_economy_slots & ~(1 << slot))


## V-ADJ: layout (enabled 0-1, profile 0-2, toggles bits 0-3), then the policy; a refusal is never a strike. Profile 1
## (caretaker) is system only (05 s8): never accepted from a client.
func _adjutant(cmd: Command, slot: int) -> int:
	var b: PackedByteArray = cmd.payload
	if b.size() != 3 or b[0] > 1 or b[1] > 2 or b[2] > 15:
		return _strike(CommandResult.Code.REJECTED_MALFORMED)
	if b[0] == 0:
		return CommandResult.Code.ACCEPTED
	if ranked or adjutant_policy == POLICY_OFF or b[1] == PROFILE_CARETAKER \
			or (adjutant_policy == POLICY_ECONOMY and (b[1] != PROFILE_ECONOMY or (auto_economy_slots & (1 << slot)) == 0)):
		return CommandResult.Code.REJECTED_NO_RIGHTS
	return CommandResult.Code.ACCEPTED
