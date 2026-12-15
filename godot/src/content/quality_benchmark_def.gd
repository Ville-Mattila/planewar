class_name QualityBenchmarkDef extends Def
## quality_tiers.json `benchmark` block (03 s13, 06 s9.3, R0 C2-29, TA-31): the 2 s tier benchmark, the p90 thresholds,
## the platform core cap and the runtime downshift rule. Field defaults mirror the file so a missing block still works.

var duration_s: float = 2.0
var chunk_count: int = 20
var chunk_depth: int = 5
var icon_count: int = 400
var builds_per_frame: int = 2
var warmup_frames: int = 3
var p90_high_ms: float = 12.0
var p90_medium_ms: float = 22.0
var p90_high_phone_ms: float = 10.0
var min_cores_high: int = 4
var downshift_window_s: float = 10.0
var downshift_over_factor: float = 1.25
var downshift_sustain_s: float = 20.0

const SPEC: Dictionary = {
	"f": "duration_s p90_high_ms p90_medium_ms p90_high_phone_ms",
	"i": "chunk_count chunk_depth icon_count builds_per_frame warmup_frames min_cores_high",
	"extra": "downshift",
}


static func from_dict(d: Dictionary) -> QualityBenchmarkDef:
	var b: QualityBenchmarkDef = QualityBenchmarkDef.new()
	b._read_singleton(d, &"quality_benchmark")
	b._fill(d, SPEC)
	var ds: Variant = d.get("downshift")
	if typeof(ds) == TYPE_DICTIONARY:
		var dd: Dictionary = ds
		b.downshift_window_s = Def.num(dd.get("window_s", b.downshift_window_s))
		b.downshift_over_factor = Def.num(dd.get("over_factor", b.downshift_over_factor))
		b.downshift_sustain_s = Def.num(dd.get("sustain_s", b.downshift_sustain_s))
	return b
