class_name PredictStats extends RefCounted
## Prediction's counters and the optional reconciliation-error record (tests, perf notes, the S-NET-1 telemetry of
## 04 s5.3). Plain fields; `record` appends only while `record_errors` is set and below ERRORS_MAX.

const ERRORS_MAX: int = 65536

var reconciles: int = 0                     ## snapshot ticks compared against the prediction
var corrections: int = 0                    ## reconciles that moved the prediction (and replayed)
var hard_snaps: int = 0                     ## > Prediction.HARD_SNAP_M, or the snapshot tick outside the ring
var replayed: int = 0                       ## step_ship calls spent replaying
var assist_ticks: int = 0                   ## first-time predicted ticks on which Assist.auto_dock acted
var claims: int = 0                         ## predicted W12 DOCK claims (A-165)
var unclaimed: int = 0                      ## predicted claims the server did not make (latch cleared by a snapshot)
var stale_dropped: int = 0                  ## POSSESS_ACK / RELEASED of another epoch or entity, or not bindable
var record_errors: bool = false
var errors: PackedFloat32Array = PackedFloat32Array()   ## |server - predicted| position at each reconcile, m
var error_ticks: PackedInt32Array = PackedInt32Array()  ## the snapshot tick of each entry


func record(tick: int, err: float) -> void:
	if record_errors and errors.size() < ERRORS_MAX:
		var _a: bool = errors.push_back(err)
		var _b: bool = error_ticks.push_back(tick)
