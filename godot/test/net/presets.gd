class_name NetPresets extends RefCounted
## The 04 s15.1 link presets by name, for tests and runners (NET-24). The numbers live once in FaultModel.preset
## (LocalTransport; `latency_ms` = half the stated round trip, R0 A-193); tools/netem.sh mirrors them for real sockets and tools/tests/test_netem.py fails when they differ.

const NAMES: PackedStringArray = ["LAN", "GOOD", "TARGET", "BAD", "MOBILE_SWITCH", "TAB_STALL"]   # FaultModel.Preset order


## FaultModel.Preset for `preset_name`, -1 when unknown.
static func index_of(preset_name: String) -> int:
	return NAMES.find(preset_name)


## The FaultModel of `preset_name`, null when unknown.
static func model(preset_name: String, seed_arg: int = 1) -> FaultModel:
	var i: int = index_of(preset_name)
	return null if i < 0 else FaultModel.preset(i as FaultModel.Preset, seed_arg)
