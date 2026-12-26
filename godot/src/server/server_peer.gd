class_name ServerPeer extends RefCounted
## One connection's server-side net state (04 s7; NET-15): its ClientLink (handshake, queues, rate limits), the
## BaselineStore mirror of what it acked, its InterestClient (tiers, roster joins / leaves), the Roster it holds (the
## ENTITY_META / ROSTER_REMOVE it was sent; EventAudience reads it), the keyframe policy and rolling refresh (NET-07), the
## INPUT jitter buffer (NET-03) and the reused pilot block. `send` counts bytes per channel for the bandwidth report.
## ServerSession owns the per-tick order; this class only holds state and sends.

var key: int                                ## transport index << 16 | conn (unique across listeners)
var link: ClientLink
var store: BaselineStore
var interest: InterestClient
var roster: Roster = Roster.new()
var audience: EventAudience
var keyframes: KeyframePolicy = KeyframePolicy.new()
var refresh: RollingRefresh = RollingRefresh.new()
var inputs: InputBuffer = InputBuffer.new()
var pilot: PilotBlock = PilotBlock.new()
var acked_epoch: int = HandoffFlow.NOT_ACKED   ## epoch of the last POSSESS_ACK sent on this connection (NET-19)
var joined: bool = false                    ## the join KEYFRAME(ALL) has been sent
var kf_scope: int = KeyframePolicy.NONE     ## the keyframe due this tick (set in the interest phase, sent right after META)
var kf_indices: PackedInt32Array = PackedInt32Array()
var c_live: PackedInt32Array = PackedInt32Array()      ## scratch: c_set entries present, visible and held this tick
var refresh_out: PackedInt32Array = PackedInt32Array() ## scratch: this tick's rolling-refresh FULLs
var bytes_out: PackedInt64Array = PackedInt64Array()   ## per channel, since join
var packets_out: PackedInt64Array = PackedInt64Array()
var max_unreliable: int = 0                 ## largest packet sent on channels 1-2
var snapshot_ticks: int = 0                 ## ticks with a SNAPSHOT (bandwidth denominators)
var keyframes_sent: int = 0
var playing_since: int = 0                  ## server tick of the join keyframe
var governor: RateGovernor = RateGovernor.new()   ## 04 s4.2 (NET-09): applied in ServerFeed.assign, observed per tick
var detail: TeamDetailSender = null         ## TEAM_DETAIL change tracking (TeamDetailFeed; NET-20)
var replaced: bool = false                  ## a reconnect took this connection's seat: its close is no disconnect
var reconnecting: bool = false              ## HELLO carried the seat's secret, or took a live link's seat
var quit: bool = false                      ## LEAVE(QUIT): no grace (04 NQ5)
var status_told: bool = false               ## the PLAYER_STATUS table was sent after the join
var spectating: bool = false                ## a spectator link (NET-26, server/spectator): no seat, sees everything
var team_out: bool = false                  ## its team is defeated: a seated player that watches (NET-70, TeamOut)
var team_out_due: bool = false              ## this tick's KEYFRAME is the switch to watching (NET-35 counts it apart)
var team_out_keyframes: int = 0
var delayed: DelayedTransport = null        ## its delay buffer (also `link.transport`), null = live
var nonce: PackedByteArray = PackedByteArray()   ## the spectator token's nonce (empty: tokenless)
var follow_id: int = EntityId.NULL_ID       ## SPECTATE_FOLLOW target, NULL_ID = free camera
var due_b: bool = false                     ## a tier B / C that fell on a skipped snapshot tick (A-202 (3d))
var due_c: bool = false
var b_live: PackedInt32Array = PackedInt32Array()     ## scratch: the B list sent late
var pause_logged: bool = false


## Commands refused and every team visible: a spectator, or a player of a defeated team.
func watches() -> bool:
	return spectating or team_out


## The transport under the delay buffer: what the governor observes, so a delayed link is governed like any (A-203).
func wire() -> Transport:
	return link.transport if delayed == null else delayed.inner


func _init(p_key: int, p_link: ClientLink) -> void:
	key = p_key
	link = p_link
	store = BaselineStore.new(0)
	interest = InterestClient.new(0, 0)
	audience = EventAudience.new(roster)
	var _a: int = bytes_out.resize(Protocol.CHANNEL_COUNT)
	var _b: int = packets_out.resize(Protocol.CHANNEL_COUNT)


## Fresh per-player state once the link is LOADED: team-bound store, interest client keyed by slot (keeping the camera
## tier and focus cell of an INTEREST_HINT that arrived before LOADED), empty roster.
func begin_play(slot: int, team: int, tick: int) -> void:
	store = BaselineStore.new(team)
	var tier: int = interest.camera_tier
	var focus: int = interest.focus_cell
	interest = InterestClient.new(slot & 0xFF, team)
	interest.camera_tier = tier
	interest.focus_cell = focus
	roster.clear()
	audience.team = team
	audience.player = slot
	audience.possessed_slot = -1
	refresh.reset()
	keyframes.start(tick)
	joined = false
	due_b = false
	due_c = false
	acked_epoch = HandoffFlow.NOT_ACKED


## Sends on `channel` (reliable on the reliable channels, as the channel mode decides) and counts the bytes.
func send(channel: int, bytes: PackedByteArray) -> void:
	if bytes.is_empty():
		return
	var reliable: bool = Protocol.CHANNEL_MODE[channel] == Protocol.ChannelMode.RELIABLE_ORDERED
	link.transport.send(link.conn, channel, bytes, reliable)
	bytes_out[channel] += bytes.size()
	packets_out[channel] += 1
	if not reliable:
		max_unreliable = maxi(max_unreliable, bytes.size())


func send_all(channel: int, list: Array[PackedByteArray]) -> void:
	for b: PackedByteArray in list:
		send(channel, b)


func is_playing() -> bool:
	return link.state == ClientLink.State.PLAYING

