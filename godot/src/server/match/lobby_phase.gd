class_name LobbyPhase extends RefCounted
## The doctrine pick of one match's LOBBY phase (R0 C2-16, O-6; 04 s2.3, s8; NET-46), owned by MatchLifecycle. It keeps
## per player slot the pick and its lock (by slot, so a reconnecting player keeps them), applies DOCTRINE_PICK, rolls a
## random doctrine for every slot without a locked one, and sends LOBBY_STATE to the listening peers when it changes.
## While the pick is blind (`config.doctrine_blind`) no message carries a doctrine before the reveal, and nothing here
## logs one. Slots of the config without a player are bots from the start.

const MISSION: StringName = &"mission"      ## ModeDef.doctrine_pick: the mission sets doctrines, nothing is rolled
const NO_PICK: int = -1

var rng: RandomNumberGenerator = RandomNumberGenerator.new()   ## the random fallback (tests seed it)
var revealed: bool = false

var _content: ContentSet
var _config: MatchConfig
var _pick: PackedInt32Array = PackedInt32Array()      ## per slot: content.doctrines index, NO_PICK
var _locked: PackedByteArray = PackedByteArray()
var _sent: Dictionary[int, PackedByteArray] = {}      ## peer key -> last message, countdown blanked


func _init(content: ContentSet, config: MatchConfig) -> void:
	_content = content
	_config = config
	var _a: int = _pick.resize(PlayerTable.SLOTS)
	var _b: int = _locked.resize(PlayerTable.SLOTS)
	_pick.fill(NO_PICK)
	for i: int in config.player_slot.size():
		var d: int = config.player_doctrine[i]
		if d != MatchConfig.DOCTRINE_PICK_IN_LOBBY:
			_pick[config.player_slot[i]] = d             # a custom host's locked doctrine (B.6)
			_locked[config.player_slot[i]] = 1


## The config's slots without a player: bots of the match.
func open_slots() -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	for s: int in _config.slots:
		if not _config.player_slot.has(s):
			var _a: bool = out.push_back(s)
	out.sort()
	return out


func team_of(slot: int) -> int:
	return _config.team_of(slot)


## True when player `slot` carries the "Auto economy" tag (its preference, where the policy allows one).
func auto_economy(slot: int) -> bool:
	var i: int = _config.player_slot.find(slot)
	return i >= 0 and _config.player_adjutant[i] == "economy" and _config.adjutant_policy != &"off" and not _config.ranked


func locked(slot: int) -> bool:
	return slot >= 0 and slot < PlayerTable.SLOTS and _locked[slot] != 0


## One DOCTRINE_PICK of player `slot` (V-LOBBY): false, and nothing changes, after the reveal, for a slot without a
## player, for an already locked slot or a doctrine the content does not have. Never a strike.
func pick(slot: int, doctrine: int, lock: bool) -> bool:
	if revealed or not _config.player_slot.has(slot) or _locked[slot] != 0 or not _pickable(doctrine):
		return false
	_pick[slot] = doctrine
	_locked[slot] = 1 if lock else 0
	return true


## One DOCTRINE_PICK packet from player `slot` (ServerIngress, LOBBY phase only); a malformed one is ignored.
func submit(slot: int, b: PackedByteArray) -> void:
	var out: PackedInt64Array = PackedInt64Array()
	if LobbyState.decode_pick(b, out):
		var _a: bool = pick(slot, int(out[0]), out[1] != 0)


## The seat of `slot` has a link.
static func connected(session: ServerSession, slot: int) -> bool:
	var seat: int = session.seat_slot.find(slot)
	return seat >= 0 and session.seat_key[seat] != 0


## A seated human (a WELCOME was sent) whose link is gone and who may still return (R0 B.41 A-201). LEAVE(QUIT) is not.
static func held(session: ServerSession, slot: int) -> bool:
	var status: int = session.reconnect.status[slot]
	return status == Protocol.PlayerStatus.DISCONNECTED_GRACE or status == Protocol.PlayerStatus.BOT_TAKEOVER


## Every connected player has locked, and no seated human in grace is without a lock.
func all_locked(session: ServerSession) -> bool:
	for slot: int in _config.player_slot:
		if _locked[slot] == 0 and (connected(session, slot) or held(session, slot)):
			return false
	return true


## Closes the pick: every slot without a locked doctrine gets a random one (not in mission modes).
func reveal() -> void:
	var m: ModeDef = MatchConfig.mode_def(_config.mode, _content)
	var roll: bool = m == null or m.doctrine_pick != MISSION
	var choices: PackedInt32Array = PackedInt32Array()
	for i: int in _content.doctrines.size():
		if _pickable(i):
			var _a: bool = choices.push_back(i)
	var sorted: PackedInt32Array = _config.slots.duplicate()
	sorted.sort()
	for s: int in sorted:
		if _locked[s] != 0:
			continue
		_pick[s] = choices[rng.randi_range(0, choices.size() - 1)] if roll and not choices.is_empty() else NO_PICK
	revealed = true


## The doctrine id `slot` plays with (&"" none): what `SimWorld.add_player` takes. Call after `reveal`.
func doctrine_id(slot: int) -> StringName:
	var d: int = _pick[slot]
	return _content.doctrines[d].id if d >= 0 and d < _content.doctrines.size() else &""


## The current LOBBY_STATE: `countdown_ticks` is LobbyState.NOT_STARTED before the window opens.
func state(session: ServerSession, countdown_ticks: int) -> LobbyState:
	var out: LobbyState = LobbyState.new()
	out.revealed = revealed
	out.countdown_ticks = countdown_ticks
	var sorted: PackedInt32Array = _config.slots.duplicate()
	sorted.sort()
	var shown: bool = revealed or not _config.doctrine_blind
	for s: int in sorted:
		var here: bool = connected(session, s)
		var bits: int = Protocol.LOBBY_SLOT_LOCKED if _locked[s] != 0 else 0
		var bot: bool = not _config.player_slot.has(s) or (revealed and not here and not held(session, s))
		bits |= Protocol.LOBBY_SLOT_AUTO_ECONOMY if auto_economy(s) and not bot else 0   # truthful: a bot has no profile
		bits |= Protocol.LOBBY_SLOT_CONNECTED if here else 0
		bits |= Protocol.LOBBY_SLOT_BOT if bot else 0
		var d: int = _pick[s] if shown and _pick[s] != NO_PICK else Protocol.DOCTRINE_HIDDEN
		out.add(s, bits, d)
	return out


## Sends LOBBY_STATE to every listening peer whose last one differs in anything but the countdown.
func send(session: ServerSession, countdown_ticks: int) -> void:
	var s: LobbyState = state(session, countdown_ticks)
	var message: PackedByteArray = LobbyState.encode(s)
	s.countdown_ticks = 0 if countdown_ticks != LobbyState.NOT_STARTED else countdown_ticks
	var key: PackedByteArray = LobbyState.encode(s)
	for p: ServerPeer in session.peers():
		if _listening(p) and _sent.get(p.key, PackedByteArray()) != key:
			_sent[p.key] = key
			p.send(Protocol.CH_CONTROL, message)


func _pickable(doctrine: int) -> bool:
	return doctrine >= 0 and doctrine < _content.doctrines.size() and _content.doctrines[doctrine].status == &"core"


static func _listening(p: ServerPeer) -> bool:
	return p.link.state >= ClientLink.State.LOADING and p.link.state < ClientLink.State.CLOSING
