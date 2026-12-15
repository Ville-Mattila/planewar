class_name QualityManager extends Node
## TA-31: the quality tier system (03 s13, R0 C2-29). Owns the active tier (LOW / MEDIUM / HIGH, `quality_tiers.json`
## order), picks it, applies it and steps it down under sustained load.
##
## Selection: a user preference (`quality_tier` setting: "auto" or a tier id) wins; "auto" uses the stored benchmark
## result (`quality_auto_tier`), else the platform default until `start_benchmark` (inside the pre-warm window) has
## run once (`needs_benchmark`). Downshift: `QualityDownshift` over the frame times (while `monitoring`); one step
## down per trigger, never up on its own, and recorded as the new auto tier. While a match is bound (`bind_live`)
## the tier is bounded by the one the pools were allocated for, so a live settings change only ever lowers; the
## full choice applies at the next match. 06 owns the settings UI: it calls `apply_prefs` / `set_preference`.

signal tier_changed(tier: QualityTierDef, reason: StringName)

const PREF_AUTO: StringName = &"auto"
const KEY_PREF: String = "quality_tier"
const KEY_AUTO: String = "quality_auto_tier"
const REASON_DEFAULT: StringName = &"default"
const REASON_BENCHMARK: StringName = &"benchmark"
const REASON_SETTING: StringName = &"setting"
const REASON_DOWNSHIFT: StringName = &"downshift"

var tiers: Array[QualityTierDef] = []
var probe: QualityProbe = null
var current: QualityTierDef = null
var budget: QualityBudget = QualityBudget.new()
var preference: StringName = PREF_AUTO
var auto_tier: StringName = &""
var downshifts: int = 0
var monitoring: bool = false
var viewport: Viewport = null
var bench: QualityBenchmarkDef = QualityBenchmarkDef.new()   ## ContentDB.quality_benchmark
var monitor: QualityDownshift = QualityDownshift.new()

var _targets: QualityTargets = null
var _alloc: int = -1          ## tier index the bound match allocated for, -1 = none bound
var _idx: int = -1


## `p_tiers` is `ContentDB.quality_tiers` (low, medium, high). Picks the starting tier and applies it.
func setup(p_tiers: Array[QualityTierDef], p_probe: QualityProbe, p_viewport: Viewport, p_bench: QualityBenchmarkDef = null) -> Error:
	if p_tiers.is_empty():
		return ERR_INVALID_DATA
	tiers = p_tiers
	probe = p_probe if p_probe != null else QualityProbe.detect()
	viewport = p_viewport
	if p_bench != null:
		bench = p_bench
	monitor = QualityDownshift.new(60, bench)
	_select(REASON_DEFAULT)
	return OK


func tier_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for t: QualityTierDef in tiers:
		out.append(t.id)
	return out


func index_of(id: StringName) -> int:
	for i: int in tiers.size():
		if tiers[i].id == id:
			return i
	return -1


## True on a first run: auto preference and no stored benchmark result.
func needs_benchmark() -> bool:
	return preference == PREF_AUTO and index_of(auto_tier) < 0


## Adds the 2 s benchmark under `host` (the pre-warm window) and applies its verdict when it finishes.
func start_benchmark(host: Node, terrain: Terrain = null) -> QualityBenchmark:
	var b: QualityBenchmark = QualityBenchmark.new()
	host.add_child(b)
	var _c: int = b.finished.connect(_on_benchmark_finished.bind(b))
	b.begin(terrain if terrain != null else Terrain.new(), true, bench)
	return b


## Records the benchmark verdict (06 s9.3 p90 rule + platform cap) as the auto tier.
func on_benchmark(p90_ms: float) -> void:
	auto_tier = QualitySelector.pick(p90_ms, probe, tier_ids(), bench)
	_select(REASON_BENCHMARK)


## Settings hook: reads `quality_tier` and `quality_auto_tier` from the settings dictionary and re-applies.
func apply_prefs(prefs: Dictionary) -> void:
	preference = StringName(str(prefs.get(KEY_PREF, PREF_AUTO)))
	if preference != PREF_AUTO and index_of(preference) < 0:
		preference = PREF_AUTO
	auto_tier = StringName(str(prefs.get(KEY_AUTO, auto_tier)))
	_select(REASON_SETTING)


## The values 06's settings store persists.
func to_prefs() -> Dictionary:
	return {KEY_PREF: String(preference), KEY_AUTO: String(auto_tier)}


## User choice from the settings UI: "auto" or a tier id (unknown ids are ignored).
func set_preference(id: StringName) -> void:
	if id != PREF_AUTO and index_of(id) < 0:
		return
	preference = id
	_select(REASON_SETTING)


## A running match registers its live objects; the tier is applied to them at once and bounded by their allocation.
func bind_live(targets: QualityTargets) -> void:
	_targets = targets
	_alloc = _idx
	monitoring = true
	_apply_index(_idx, REASON_SETTING)


func unbind_live() -> void:
	_targets = null
	_alloc = -1
	monitoring = false
	_select(REASON_SETTING)


func _process(delta: float) -> void:
	var _s: bool = step(delta)


## Feeds one frame to the downshift monitor while `monitoring`; true when it stepped a tier down.
func step(delta: float) -> bool:
	if not monitoring or current == null or not monitor.feed(delta):
		return false
	return downshift()


## One step down (no-op at LOW). The result becomes the auto tier so the next session starts there.
func downshift() -> bool:
	if _idx <= 0:
		monitor.rearm(monitor.target_fps)
		return false
	downshifts += 1
	if preference == PREF_AUTO:
		auto_tier = tiers[_idx - 1].id
	_apply_index(_idx - 1, REASON_DOWNSHIFT)
	return true


func _on_benchmark_finished(p90_ms: float, _n: int, b: QualityBenchmark) -> void:
	b.queue_free()
	on_benchmark(p90_ms)


func _select(reason: StringName) -> void:
	var i: int = _resolve()
	if _alloc >= 0:
		i = mini(i, _alloc)
	_apply_index(i, reason)


func _resolve() -> int:
	if preference != PREF_AUTO and index_of(preference) >= 0:
		return index_of(preference)
	if index_of(auto_tier) >= 0:
		return index_of(auto_tier)
	return maxi(0, index_of(QualitySelector.default_id(probe, tier_ids(), bench)))


func _apply_index(i: int, reason: StringName) -> void:
	_idx = clampi(i, 0, tiers.size() - 1)
	current = tiers[_idx]
	budget = QualityBudget.from_dict(current.raw)
	var sun: DirectionalLight3D = _targets.sun if _targets != null else null
	var _scale: float = QualityApplier.apply_engine(current, probe, viewport, sun)
	if _targets != null:
		QualityLive.apply(current, _targets)
	monitor.rearm(roundi(Def.num(current.raw.get("target_fps", 60))))
	tier_changed.emit(current, reason)
