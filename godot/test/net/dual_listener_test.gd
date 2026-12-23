class_name DualListenerTest
extends Node
## dual_listener_test (NET-24; 04 s15.2, nightly): DualListenerRig under `tools/netem.sh`.
##   tools/netem.sh run TARGET -- godot --headless --path godot res://test/net/dual_listener_test.tscn -- \
##       --preset=TARGET [--seconds=60] [--warmup=5] [--history[=path]]
## Not a gdUnit suite: it needs the netem qdisc (CAP_NET_ADMIN) and a minute of real time; the PR-time run of the same
## rig without netem is test_dual_listener.gd. Exit 0 pass, 1 a DualListenerRig.failures line (or, on the pinned
## runner only, server tick p95 over budget), 2 bad arguments or sockets / join failed.
## `--preset` names the netem preset in force; the run fails when the link does not show its delay.

const TICK_P95_BUDGET_US: int = 25000       ## 01 s8 server tick p95 (03 s4.4), pinned runner only
const EXIT_FAIL: int = 1
const EXIT_SETUP: int = 2


func _ready() -> void:
	var preset: String = "LAN"
	var seconds: int = 60
	var warmup: int = 5
	var history: String = ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--preset="):
			preset = arg.trim_prefix("--preset=")
		elif arg.begins_with("--seconds="):
			seconds = maxi(int(arg.trim_prefix("--seconds=")), 1)
		elif arg.begins_with("--warmup="):
			warmup = maxi(int(arg.trim_prefix("--warmup=")), 0)
		elif arg == "--history":
			history = ProjectSettings.globalize_path("res://").path_join("../perf/history.jsonl")
		elif arg.begins_with("--history="):
			history = arg.trim_prefix("--history=")
		else:
			_finish(EXIT_SETUP, "unknown argument " + arg)
			return
	var model: FaultModel = NetPresets.model(preset)
	if model == null:
		_finish(EXIT_SETUP, "unknown preset " + preset)
		return
	var rig: DualListenerRig = DualListenerRig.new()
	if not rig.open() or not rig.join():
		rig.close()
		_finish(EXIT_SETUP, "sockets or join failed: %d of %d PLAYING" % [rig.playing_count(), DualListenerRig.CLIENTS])
		return
	for _i: int in warmup * DualListenerRig.HZ:
		rig.step()
	var r: DualListenerRig.Report = rig.measure(seconds * DualListenerRig.HZ)
	rig.close()
	_print_report(preset, r)
	if history != "" and not _append_history(history, preset, r):
		_finish(EXIT_SETUP, "cannot write " + history)
		return
	for line: String in DualListenerRig.gaps(r):
		print("DUAL_LISTENER GAP ", line)
	var bad: PackedStringArray = DualListenerRig.failures(r, model.latency_ms)
	if not PerfGate.check("dual_listener.server_tick_p95", r.tick_p95_us, TICK_P95_BUDGET_US, "01-s8-tick-p95"):
		var _a: bool = bad.push_back("server tick p95 %d us > %d" % [r.tick_p95_us, TICK_P95_BUDGET_US])
	for line: String in bad:
		printerr("DUAL_LISTENER FAIL ", line)
	_finish(0 if bad.is_empty() else EXIT_FAIL, "")


func _finish(code: int, why: String) -> void:
	if why != "":
		printerr("DUAL_LISTENER FAIL ", why)
	print("DUAL_LISTENER exit=%d" % code)
	get_tree().quit(code)


func _print_report(preset: String, r: DualListenerRig.Report) -> void:
	for i: int in r.link_bps.size():
		print("DUAL_LISTENER client=%d transport=%s payload_Bps=%.0f link_Bps=%.0f" % [i, r.kinds[i], r.payload_bps[i], r.link_bps[i]])
	print("DUAL_LISTENER snapshot_ratio enet_clients+ws_clients=", r.snapshot_ratios)
	print(("DUAL_LISTENER preset=%s playing=%d entities=%d ticks=%d wall_s=%.1f msgs_per_s=%.1f enet_datagrams_per_s=%.1f "
			+ "enet_header_Bps=%.0f enet_tick_flush_saving_Bps_est=%.0f ws_header_is_estimate=1 enet_rtt_min_ms=%d "
			+ "snapshot_ratio_min=%.3f max_unreliable=%d server_tick_us p50=%d p95=%d") % [preset, r.playing, r.entities,
			r.ticks, r.wall_s, r.packets_ps, r.enet_datagrams_ps, r.enet_header_bps, r.enet_flush_saving_bps,
			r.enet_rtt_min_ms, r.snapshot_ratio_min, r.max_unreliable, r.tick_p50_us, r.tick_p95_us])


## perf/history.jsonl rows (03 s14 shape {sha, runner, scenario, row, p50, p95, p99}).
func _append_history(path: String, preset: String, r: DualListenerRig.Report) -> bool:
	var dir: String = path.get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(dir):
		var _mk: Error = DirAccess.make_dir_recursive_absolute(dir)
	var f: FileAccess = FileAccess.open(path, FileAccess.READ_WRITE if FileAccess.file_exists(path) else FileAccess.WRITE)
	if f == null:
		return false
	f.seek_end()
	var mean: float = 0.0
	var worst: float = 0.0
	for v: float in r.link_bps:
		mean += v / float(r.link_bps.size())
		worst = maxf(worst, v)
	var sorted: PackedFloat64Array = r.second_bps
	var bytes_row: Dictionary = {"scenario": "dual_listener_" + preset.to_lower(), "row": "link_bytes_per_s_per_client",
		"p50": roundi(DualListenerRig.percentile_f(sorted, 0.5)), "p95": roundi(DualListenerRig.percentile_f(sorted, 0.95)),
		"p99": roundi(DualListenerRig.percentile_f(sorted, 0.99)), "client_mean": roundi(mean), "client_max": roundi(worst),
		"enet_header_bytes_per_s": roundi(r.enet_header_bps), "enet_tick_flush_saving_est": roundi(r.enet_flush_saving_bps),
		"entities": r.entities, "clients": r.link_bps.size()}
	var tick_row: Dictionary = {"scenario": "dual_listener_" + preset.to_lower(), "row": "server_tick_us",
		"p50": r.tick_p50_us, "p95": r.tick_p95_us, "p99": r.tick_p99_us, "budget_us": TICK_P95_BUDGET_US}
	var ratio_row: Dictionary = DualListenerRig.ratio_row(r)
	ratio_row["scenario"] = "dual_listener_" + preset.to_lower()
	for row: Dictionary in [bytes_row, tick_row, ratio_row]:
		row["sha"] = _env("GITHUB_SHA", "local")
		row["runner"] = _env("RUNNER_NAME", "local")
		var _ok: bool = f.store_line(JSON.stringify(row))
	f.close()
	return true


static func _env(key: String, fallback: String) -> String:
	var v: String = OS.get_environment(key)
	return v if v != "" else fallback
