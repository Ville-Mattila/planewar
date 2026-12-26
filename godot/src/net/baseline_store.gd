class_name BaselineStore extends RefCounted
## Per-client ring of the last DEPTH (32) snapshot frames (04 s3.4 baseline rule). The server keeps one per
## client as the mirror of what that client holds; the client keeps its own for decoding. Frames are reused,
## never reallocated; a frame is found by tick only while its ring slot still carries that tick.
## A client acknowledges only a complete tick (every packet index 0 .. LAST received, R0 B.10 A-36), so any
## acknowledged tick, split or not, is a server baseline.

const DEPTH: int = 32

var team: int = 0
var acked_tick: int = 0                     # server: newest acked usable tick; 0 = none
var newest_tick: int = 0                    # client: newest tick with at least one packet decoded
var complete_tick: int = 0                  # client: newest complete tick (the ack it sends, A-36)
var key_tick: int = 0                       # server: the last KEYFRAME's tick, the base until a newer ack (K7); 0 = none
var _frames: Array[BaselineFrame] = []


func _init(team_id: int = 0) -> void:
	team = team_id
	for _i: int in DEPTH:
		_frames.append(BaselineFrame.new())


## The frame for tick `t`, or null when it was never built or has been overwritten.
func frame_at(t: int) -> BaselineFrame:
	if t <= 0:
		return null
	var f: BaselineFrame = _frames[t % DEPTH]
	return f if f.tick == t else null


## Starts frame `t` as a copy of frame `base_tick` (or empty when base_tick is 0 or missing).
func begin(t: int, base_tick: int) -> BaselineFrame:
	var f: BaselineFrame = _frames[t % DEPTH]
	var b: BaselineFrame = frame_at(base_tick)
	if b == null or b == f:
		f.clear(t)
	else:
		f.copy_from(b, t)
	return f


## Server: the client acknowledged tick `t` (INPUT / SNAPSHOT_ACK ack_tick). Only usable frames advance.
func ack(t: int) -> void:
	var f: BaselineFrame = frame_at(t)
	if f != null and f.usable and t > acked_tick:
		acked_tick = t


## Server: the baseline to encode tick `t` against (K7). The newest acked tick when it is newer than the last
## KEYFRAME's and still within DEPTH ticks; while nothing newer is acked, the KEYFRAME's tick at any age, except on the
## ticks that would overwrite its ring slot; else 0.
func base_for(t: int) -> int:
	if acked_tick > key_tick:
		return acked_tick if t > acked_tick and t - acked_tick < DEPTH and frame_at(acked_tick) != null else 0
	var holds_key: bool = key_tick > 0 and t > key_tick and (t - key_tick) % DEPTH != 0 and frame_at(key_tick) != null
	return key_tick if holds_key else 0


## Forget everything (keyframe reset, NET-07).
func reset() -> void:
	acked_tick = 0
	newest_tick = 0
	complete_tick = 0
	key_tick = 0
	for f: BaselineFrame in _frames:
		f.tick = 0
		f.usable = false
