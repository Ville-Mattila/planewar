class_name ClientLobby extends RefCounted
## The client's side of the LOBBY phase (NET-46): the latest LOBBY_STATE, applied to the player table and, once REVEALED,
## to Prediction (`set_doctrine`, so a doctrine-modified ship predicts with the defs the server resolves). The UI polls
## `revision`; it sends picks with `ClientSession.pick_doctrine`.

var state: LobbyState = LobbyState.new()     ## empty until the first LOBBY_STATE
var revision: int = 0                        ## +1 per applied LOBBY_STATE

var _next: LobbyState = LobbyState.new()
var _received_ms: float = 0.0


## One LOBBY_STATE received at `now_ms`; false when malformed (nothing changes).
func apply(b: PackedByteArray, now_ms: float, players: NetPlayers, prediction: Prediction) -> bool:
	if not LobbyState.decode(b, _next):
		return false
	var swap: LobbyState = state
	state = _next
	_next = swap
	_received_ms = now_ms
	revision += 1
	for k: int in state.slot.size():
		var s: int = state.slot[k]
		if players.listed[s] != 0:
			# at the reveal BOT is final: an OPEN slot, or a configured human who is absent when the pick closes
			if state.revealed and (state.flags[k] & Protocol.LOBBY_SLOT_BOT) != 0:
				players.kind[s] = Protocol.PlayerKind.BOT
			if state.doctrine[k] != Protocol.DOCTRINE_HIDDEN:
				players.doctrine[s] = state.doctrine[k]
		if state.revealed and state.doctrine[k] != Protocol.DOCTRINE_HIDDEN:
			prediction.set_doctrine(s, state.doctrine[k])
	return true


## Protocol.LOBBY_SLOT_* of player `slot` (0 when not listed).
func flags_of(slot: int) -> int:
	var k: int = state.index_of(slot)
	return state.flags[k] if k >= 0 else 0


## Doctrine index shown for `slot`, DOCTRINE_HIDDEN before the reveal of a blind pick.
func doctrine_of(slot: int) -> int:
	var k: int = state.index_of(slot)
	return state.doctrine[k] if k >= 0 else Protocol.DOCTRINE_HIDDEN


## Seconds left in the pick window at `now_ms`, counted down locally; -1 before the window opens.
func remaining_s(now_ms: float, tick_hz: int) -> float:
	if revision == 0 or state.countdown_ticks == LobbyState.NOT_STARTED:
		return -1.0
	return maxf(float(state.countdown_ticks) / float(tick_hz) - (now_ms - _received_ms) / 1000.0, 0.0)
