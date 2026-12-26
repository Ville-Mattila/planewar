class_name NetPlayers extends RefCounted
## The client's player table (R0 B.8 A-8, B.22 A-111): WELCOME's players (kind, team, doctrine), PLAYER_STATUS and the
## unit each player possesses (POSSESSED / RELEASED). `player_state` reads are `NetTeamReads`'.

const SLOTS: int = 8

var listed: PackedByteArray = PackedByteArray()      ## 1 = the slot is in WELCOME's player table
var kind: PackedInt32Array = PackedInt32Array()      ## Protocol.PlayerKind (equals PlayerTable.KIND_*)
var team: PackedInt32Array = PackedInt32Array()
var doctrine: PackedInt32Array = PackedInt32Array()  ## index into content.doctrines; DOCTRINE_HIDDEN = unknown / none
var status: PackedInt32Array = PackedInt32Array()    ## Protocol.PlayerStatus, -1 none received
var status_tick: PackedInt32Array = PackedInt32Array()   ## tick the status arrived
var team_out: PackedByteArray = PackedByteArray()    ## 1 = PLAYER_STATUS flag TEAM_OUT (R0 A-209): the slot only watches
var possessed: PackedInt32Array = PackedInt32Array() ## roster index of the possessed unit, -1 none


func _init() -> void:
	var _r: int = listed.resize(SLOTS) | kind.resize(SLOTS) | team.resize(SLOTS) | doctrine.resize(SLOTS)
	_r = status.resize(SLOTS) | status_tick.resize(SLOTS) | possessed.resize(SLOTS) | team_out.resize(SLOTS)
	clear()


func clear() -> void:
	listed.fill(0)
	kind.fill(0)
	team.fill(0)
	doctrine.fill(Protocol.DOCTRINE_HIDDEN)
	status.fill(-1)
	status_tick.fill(-1)
	possessed.fill(-1)
	team_out.fill(0)


func set_welcome(w: WelcomeInfo) -> void:
	clear()
	for k: int in w.player_slot.size():
		var s: int = w.player_slot[k]
		if s >= 0 and s < SLOTS:
			listed[s] = 1
			kind[s] = w.player_kind[k]
			team[s] = w.player_team[k]
			doctrine[s] = w.player_doctrine[k]


func on_status(slot: int, value: int, at_tick: int, flags: int = 0) -> void:
	if slot >= 0 and slot < SLOTS:
		status[slot] = value
		status_tick[slot] = at_tick
		team_out[slot] = 1 if (flags & Protocol.PSTATUS_TEAM_OUT) != 0 else 0


## POSSESSED (`player` 0-7) or RELEASED (any other value) of roster index `index`.
func set_possessed(index: int, player: int) -> void:
	for s: int in SLOTS:
		if possessed[s] == index:
			possessed[s] = -1
	if player >= 0 and player < SLOTS:
		possessed[player] = index
