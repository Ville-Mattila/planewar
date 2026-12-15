class_name PadTables extends RefCounted
## AI-32: per-def pad tables of the Dart family, built once at `DartBrain.fill` (no allocation on a think). Static.


## StructureDef.pad_radius_m by def id for the structures with `pads` > 0 (0 = no service pad).
static func radius(c: ContentSet) -> PackedFloat32Array:
	var out: PackedFloat32Array = PackedFloat32Array()
	var _r: int = out.resize(DefRanges.END)
	for sd: StructureDef in c.structures:
		var d: int = c.entity_index.get(sd.id, -1)
		if d >= 0 and d < DefRanges.END and sd.pads > 0:
			out[d] = sd.pad_radius_m
	return out


## 1 by def id for a `launch_pad` structure (R0 A-189; the same key `WorldDefs.launch_pad_by_def` reads, A-19).
static func launch(c: ContentSet) -> PackedByteArray:
	var out: PackedByteArray = PackedByteArray()
	var _r: int = out.resize(DefRanges.END)
	for sd: StructureDef in c.structures:
		var d: int = c.entity_index.get(sd.id, -1)
		if d >= 0 and d < DefRanges.END and sd.raw.get("launch_pad", false) == true:   # needs content: typed field (A-19)
			out[d] = 1
	return out
