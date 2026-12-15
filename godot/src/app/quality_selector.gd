class_name QualitySelector extends RefCounted
## TA-31: pure tier selection (03 s13, R0 C2-29). One benchmark, decided by 06 s9.3's p90 rule: p90 < 12 ms HIGH,
## < 22 ms MEDIUM, else LOW; a phone gets HIGH only below 10 ms. The platform then caps the result: web-mobile LOW,
## web-desktop and Steam Deck MEDIUM (03 s13 table headers, 06 s9.4), a software rasteriser LOW, fewer than
## `MIN_CORES_HIGH` cores at most MEDIUM. Tier ids are ordered low .. high (the order of `quality_tiers.json`).

const P90_HIGH_MS: float = 12.0
const P90_MEDIUM_MS: float = 22.0
const P90_HIGH_PHONE_MS: float = 10.0
const MIN_CORES_HIGH: int = 4
const P90_FRACTION: float = 0.9


## 90th percentile of `samples` (nearest rank); 0.0 for none.
static func p90(samples: PackedFloat32Array) -> float:
	if samples.is_empty():
		return 0.0
	var s: PackedFloat32Array = samples.duplicate()
	s.sort()
	return s[clampi(ceili(P90_FRACTION * float(s.size())) - 1, 0, s.size() - 1)]


## Index into the low .. high order (0 = LOW) chosen by the p90 rule alone.
static func rule_index(p90_ms: float, phone: bool) -> int:
	var high_ms: float = P90_HIGH_PHONE_MS if phone else P90_HIGH_MS
	if p90_ms < high_ms:
		return 2
	if p90_ms < P90_MEDIUM_MS:
		return 1
	return 0


## Highest index (0 = LOW .. 2 = HIGH) the platform allows.
static func ceiling_index(probe: QualityProbe) -> int:
	if probe.is_software() or probe.is_web_mobile:
		return 0
	var c: int = 2
	if probe.is_deck or probe.is_web:
		c = 1
	if probe.processor_count < MIN_CORES_HIGH:
		c = mini(c, 1)
	return c


## The tier id for a benchmark result; `ids` is the content order low .. high (3 entries).
static func pick(p90_ms: float, probe: QualityProbe, ids: Array[StringName]) -> StringName:
	if ids.is_empty():
		return &""
	var i: int = mini(rule_index(p90_ms, probe.is_phone()), ceiling_index(probe))
	return ids[clampi(i, 0, ids.size() - 1)]


## The platform default without a benchmark: Deck and web-desktop MEDIUM, web-mobile and software LOW, else HIGH.
static func default_id(probe: QualityProbe, ids: Array[StringName]) -> StringName:
	if ids.is_empty():
		return &""
	return ids[clampi(ceiling_index(probe), 0, ids.size() - 1)]
