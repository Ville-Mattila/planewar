class_name SessionStats extends RefCounted
## The counters of one ServerSession that no link keeps for the match (04 s14; NET-35): commands by kind and result,
## snapshot bytes by tier, reconnects (counted by ReconnectFlow.joined), and what closed links had counted (`retire`). `with_live` adds the open links to a copy, so a
## reader sees match totals. Nothing here runs per entity; `command` is rate limited by the link.

const SLOTS: int = 8
const TIERS: PackedStringArray = ["a", "b", "c"]                       ## SnapshotCodec.Tier order
const REASONS: PackedStringArray = ["join", "stale_ack", "request", "team_out"]    ## why a KEYFRAME was sent

var commands: Dictionary[int, int] = {}                                ## Command.Kind << 8 | CommandResult.Code
var tier_bytes: PackedInt64Array = PackedInt64Array([0, 0, 0])
var keyframes: PackedInt64Array = PackedInt64Array([0, 0, 0, 0])       ## by REASONS
var strikes_total: int = 0
var bytes_out: PackedInt64Array = PackedInt64Array()                   ## per slot, player links only, as all below
var bytes_in: PackedInt64Array = PackedInt64Array()
var governor_ticks: PackedInt64Array = PackedInt64Array()              ## ticks not at RateGovernor.Level.NORMAL
var keyframe_resets: PackedInt64Array = PackedInt64Array()             ## stale-ack and requested KEYFRAMEs
var strikes: PackedInt64Array = PackedInt64Array()
var reconnects: PackedInt64Array = PackedInt64Array()
var _mark: PackedInt64Array = PackedInt64Array([0, 0, 0])


func _init() -> void:
	var _a: int = bytes_out.resize(SLOTS)
	var _b: int = bytes_in.resize(SLOTS)
	var _c: int = governor_ticks.resize(SLOTS)
	var _d: int = keyframe_resets.resize(SLOTS)
	var _e: int = strikes.resize(SLOTS)
	var _f: int = reconnects.resize(SLOTS)


func command(kind: int, code: int) -> void:
	var key: int = kind << 8 | code
	commands[key] = commands.get(key, 0) + 1


## Around the tick's SNAPSHOT phase: the writer's process-wide count also sees the replay's encode, which is outside.
func snapshot_begin() -> void:
	for i: int in 3:
		_mark[i] = SnapshotWriter.tier_bytes[i]


func snapshot_end() -> void:
	for i: int in 3:
		tier_bytes[i] += SnapshotWriter.tier_bytes[i] - _mark[i]


## Folds in a link that is going away (or, in a `with_live` copy, one that is open).
func retire(p: ServerPeer) -> void:
	var k: KeyframePolicy = p.keyframes
	var resets: int = k.sent_stale + k.sent_requested
	keyframes[0] += maxi(k.sent_all + k.sent_repair - resets - p.team_out_keyframes, 0)
	keyframes[1] += k.sent_stale
	keyframes[2] += k.sent_requested
	keyframes[3] += p.team_out_keyframes
	strikes_total += p.link.strikes
	var slot: int = p.link.slot
	if p.spectating or slot < 0 or slot >= SLOTS:
		return
	for b: int in p.bytes_out:
		bytes_out[slot] += b
	bytes_out[slot] += p.link.bytes_out_direct
	bytes_in[slot] += p.link.bytes_in
	governor_ticks[slot] += p.governor.reduced_ticks + p.governor.critical_ticks
	keyframe_resets[slot] += resets
	strikes[slot] += p.link.strikes


## A copy with `peers` (the open links) folded in.
func with_live(peers: Array[ServerPeer]) -> SessionStats:
	var c: SessionStats = SessionStats.new()
	c.commands = commands.duplicate()
	c.tier_bytes = tier_bytes.duplicate()
	c.keyframes = keyframes.duplicate()
	c.strikes_total = strikes_total
	c.bytes_out = bytes_out.duplicate()
	c.bytes_in = bytes_in.duplicate()
	c.governor_ticks = governor_ticks.duplicate()
	c.keyframe_resets = keyframe_resets.duplicate()
	c.strikes = strikes.duplicate()
	c.reconnects = reconnects.duplicate()
	for p: ServerPeer in peers:
		c.retire(p)
	return c
