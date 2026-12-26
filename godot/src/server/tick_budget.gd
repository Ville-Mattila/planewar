class_name TickBudget extends RefCounted
## Wall time of each phase of ServerSession.tick() (04 s7, s14), so a regression names its phase. `begin` starts a
## tick, `mark(phase)` closes the phase that just ran (phases in Phase order; a skipped phase is marked anyway and costs
## ~0), `end` closes the tick. Each phase and the total keep a ring of the last WINDOW ticks; `export` reports last / p50 /
## p95 / max in microseconds per phase (NET-35 pushes it as metrics). `current` is the phase running now (NONE outside a
## tick): the AI-only-inside-step test reads it. Row 12 of 03 s4.2 (events + interest + encode + replay, 4.0 ms p95 for
## 8 clients, R0 B.7) = INTEREST + SNAPSHOTS + EVENTS + REPLAY.

enum Phase { POLL, COMMANDS, INPUTS, SIM, INTEREST, SNAPSHOTS, EVENTS, REPLAY, HOUSEKEEPING }
const PHASE_COUNT: int = 9
const NAMES: PackedStringArray = ["poll", "commands", "inputs", "sim", "interest", "snapshots", "events", "replay",
		"housekeeping"]
const TOTAL: int = PHASE_COUNT              ## percentile / last index of the whole tick
const WINDOW: int = 900                     ## 30 s of ticks per ring
const NONE: int = -1
const HIST_BUCKETS: int = 320               ## whole match: 10 us steps to 1 ms, then 100 us, 1 ms, 10 ms

var ticks: int = 0
var current: int = NONE
var last_us: PackedInt64Array = PackedInt64Array()   ## per phase + total (index TOTAL), the last finished tick
var _ring: PackedInt64Array = PackedInt64Array()     ## (PHASE_COUNT + 1) x WINDOW
var _acc: PackedInt64Array = PackedInt64Array()      ## the running tick's per-phase time
var _t0: int = 0
var _mark: int = 0
var _hist: PackedInt32Array = PackedInt32Array()     ## (PHASE_COUNT + 1) x HIST_BUCKETS


func _init() -> void:
	var _a: int = last_us.resize(PHASE_COUNT + 1)
	var _b: int = _ring.resize((PHASE_COUNT + 1) * WINDOW)
	var _c: int = _acc.resize(PHASE_COUNT + 1)
	var _d: int = _hist.resize((PHASE_COUNT + 1) * HIST_BUCKETS)


func begin() -> void:
	_t0 = Time.get_ticks_usec()
	_mark = _t0
	_acc.fill(0)
	current = Phase.POLL


## Closes `phase` (the time since the previous mark or `begin`) and makes the next phase current.
func mark(phase: int) -> void:
	var now: int = Time.get_ticks_usec()
	if phase >= 0 and phase < PHASE_COUNT:
		_acc[phase] += now - _mark
	_mark = now
	current = phase + 1 if phase + 1 < PHASE_COUNT else NONE


func end() -> void:
	_acc[TOTAL] = Time.get_ticks_usec() - _t0
	var at: int = ticks % WINDOW
	for p: int in PHASE_COUNT + 1:
		last_us[p] = _acc[p]
		_ring[p * WINDOW + at] = _acc[p]
		_hist[p * HIST_BUCKETS + _bucket(_acc[p])] += 1
	ticks += 1
	current = NONE


## The `q` quantile (0..1, nearest rank) of phase `phase` (TOTAL = the whole tick) over the last WINDOW ticks; 0 before any.
func percentile_us(phase: int, q: float) -> int:
	var n: int = mini(ticks, WINDOW)
	if n == 0 or phase < 0 or phase > TOTAL:
		return 0
	var tmp: PackedInt64Array = _ring.slice(phase * WINDOW, phase * WINDOW + n)
	tmp.sort()
	return tmp[clampi(ceili(clampf(q, 0.0, 1.0) * float(n)) - 1, 0, n - 1)]


## Several quantiles of `percentile_us` for one sort.
func quantiles_us(phase: int, qs: PackedFloat64Array) -> PackedInt64Array:
	var out: PackedInt64Array = PackedInt64Array()
	var _r: int = out.resize(qs.size())
	var n: int = mini(ticks, WINDOW)
	if n == 0 or phase < 0 or phase > TOTAL:
		return out
	var tmp: PackedInt64Array = _ring.slice(phase * WINDOW, phase * WINDOW + n)
	tmp.sort()
	for i: int in qs.size():
		out[i] = tmp[clampi(ceili(clampf(qs[i], 0.0, 1.0) * float(n)) - 1, 0, n - 1)]
	return out


## The `q` quantile over every tick of the match, to the histogram's resolution (the bucket's upper edge); 0 before any.
func match_percentile_us(phase: int, q: float) -> int:
	if ticks == 0 or phase < 0 or phase > TOTAL:
		return 0
	var rank: int = clampi(ceili(q * float(ticks)), 1, ticks)
	var seen: int = 0
	for b: int in HIST_BUCKETS:
		seen += _hist[phase * HIST_BUCKETS + b]
		if seen >= rank:
			return _bucket_edge(b)
	return _bucket_edge(HIST_BUCKETS - 1)


static func _bucket(us: int) -> int:
	if us < 1000:
		return floori(float(us) * 0.1)
	if us < 10000:
		return 90 + floori(float(us) * 0.01)
	if us < 100000:
		return 180 + floori(float(us) * 0.001)
	return mini(270 + floori(float(us) * 0.0001), HIST_BUCKETS - 1)


static func _bucket_edge(b: int) -> int:
	if b < 100:
		return (b + 1) * 10
	if b < 190:
		return (b - 89) * 100
	if b < 280:
		return (b - 179) * 1000
	return (b - 269) * 10000


## Phase timings: {"ticks": n, "<phase>": {"last_us", "p50_us", "p95_us", "max_us"}, ..., "total": {...}, "row12_p95_us"}.
## Allocates and sorts WINDOW-long slices: for 1 Hz metrics and tests, not per tick.
func export() -> Dictionary:
	var out: Dictionary = {"ticks": ticks}
	for p: int in PHASE_COUNT + 1:
		var row: Dictionary = {"last_us": last_us[p], "p50_us": percentile_us(p, 0.5), "p95_us": percentile_us(p, 0.95),
				"max_us": percentile_us(p, 1.0)}
		out[NAMES[p] if p < PHASE_COUNT else "total"] = row
	out["row12_p95_us"] = _row12_p95()
	return out


## One log line: `TICK_BUDGET ticks=N poll=p50/p95 ... total=p50/p95 row12_p95=X` (microseconds).
func line() -> String:
	var parts: PackedStringArray = PackedStringArray(["TICK_BUDGET ticks=%d" % ticks])
	for p: int in PHASE_COUNT + 1:
		var nm: String = NAMES[p] if p < PHASE_COUNT else "total"
		var _a: bool = parts.push_back("%s=%d/%d" % [nm, percentile_us(p, 0.5), percentile_us(p, 0.95)])
	var _b: bool = parts.push_back("row12_p95=%d" % _row12_p95())
	return " ".join(parts)


## p95 over the window of the per-tick sum INTEREST + SNAPSHOTS + EVENTS + REPLAY (03 s4.2 row 12).
func _row12_p95() -> int:
	var n: int = mini(ticks, WINDOW)
	if n == 0:
		return 0
	var tmp: PackedInt64Array = PackedInt64Array()
	var _r: int = tmp.resize(n)
	for k: int in n:
		tmp[k] = _ring[Phase.INTEREST * WINDOW + k] + _ring[Phase.SNAPSHOTS * WINDOW + k] \
				+ _ring[Phase.EVENTS * WINDOW + k] + _ring[Phase.REPLAY * WINDOW + k]
	tmp.sort()
	return tmp[clampi(ceili(0.95 * float(n)) - 1, 0, n - 1)]
