class_name QualitySelector extends RefCounted
## TA-31: pure tier selection (03 s13, R0 C2-29). One benchmark, decided by 06 s9.3's p90 rule: p90 < `p90_high_ms` HIGH,
## < `p90_medium_ms` MEDIUM, else LOW; a phone gets HIGH only below `p90_high_phone_ms` (12 / 22 / 10, `quality_tiers.json` `benchmark`). The platform then caps the result: web-mobile LOW,
## web-desktop and Steam Deck MEDIUM (03 s13 table headers, 06 s9.4), a software rasteriser LOW, fewer than
## `min_cores_high` cores at most MEDIUM. Tier ids are ordered low .. high (the order of `quality_tiers.json`).

const P90_FRACTION: float = 0.9


## 90th percentile of `samples` (nearest rank); 0.0 for none.
static func p90(samples: PackedFloat32Array) -> float:
	if samples.is_empty():
		return 0.0
	var s: PackedFloat32Array = samples.duplicate()
	s.sort()
	return s[clampi(ceili(P90_FRACTION * float(s.size())) - 1, 0, s.size() - 1)]


## Index into the low .. high order (0 = LOW) chosen by the p90 rule alone.
static func rule_index(p90_ms: float, phone: bool, b: QualityBenchmarkDef) -> int:
	var high_ms: float = b.p90_high_phone_ms if phone else b.p90_high_ms
	if p90_ms < high_ms:
		return 2
	if p90_ms < b.p90_medium_ms:
		return 1
	return 0


## Highest index (0 = LOW .. 2 = HIGH) the platform allows.
static func ceiling_index(probe: QualityProbe, b: QualityBenchmarkDef) -> int:
	if probe.is_software() or probe.is_web_mobile:
		return 0
	var c: int = 2
	if probe.is_deck or probe.is_web:
		c = 1
	if probe.processor_count < b.min_cores_high:
		c = mini(c, 1)
	return c


## The tier id for a benchmark result; `ids` is the content order low .. high (3 entries).
static func pick(p90_ms: float, probe: QualityProbe, ids: Array[StringName], b: QualityBenchmarkDef) -> StringName:
	if ids.is_empty():
		return &""
	var i: int = mini(rule_index(p90_ms, probe.is_phone(), b), ceiling_index(probe, b))
	return ids[clampi(i, 0, ids.size() - 1)]


## The platform default without a benchmark: Deck and web-desktop MEDIUM, web-mobile and software LOW, else HIGH.
static func default_id(probe: QualityProbe, ids: Array[StringName], b: QualityBenchmarkDef) -> StringName:
	if ids.is_empty():
		return &""
	return ids[clampi(ceiling_index(probe, b), 0, ids.size() - 1)]
