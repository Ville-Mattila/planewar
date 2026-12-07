class_name BenchServerSession
extends Node
## ServerSession.tick() on the canonical scene (NET-15 perf note):
## godot --headless --path godot res://test/perf/bench_server_session.tscn -- [--ticks=N]
##
## ServerCanon (04 s4.5 counts on the perf_tick world, 8 ClientSessions over LocalTransport with an INTEREST_HINT each).
## After WARMUP ticks it prints BENCH_SERVER with p50 / p95 per TickBudget phase, the ServerFeed parts (frame fill,
## prepare_tick, Interest.begin_tick, shot harvest, assign x 8), the 03 s4.2 row-12 sum (interest + snapshots + events +
## replay; 4.0 ms p95 for 8 clients, R0 B.7) and the per-client payload in bytes per tick and KB/s (04 s4.6: 30 KB/s cap).
## Dev-box numbers are report-only; the pinned-runner gate is NET-64 / TA-42.

const WARMUP: int = 60


func _ready() -> void:
	var ticks: int = 300
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--ticks="):
			ticks = maxi(int(arg.trim_prefix("--ticks=")), 30)
	var canon: ServerCanon = ServerCanon.new()
	var _ok: bool = canon.build()
	canon.step(WARMUP)
	var feed: ServerFeed = canon.rig.session.feed
	var parts: Array[PackedInt64Array] = []
	for _p: int in ServerFeed.PART_COUNT:
		parts.append(PackedInt64Array())
	var b0: int = _sum(canon.bytes_per_peer())
	for _t: int in ticks:
		canon.step()
		for p: int in ServerFeed.PART_COUNT:
			var _a: bool = parts[p].push_back(feed.part_us[p])
	var per_client: float = float(_sum(canon.bytes_per_peer()) - b0) / float(ServerCanon.CLIENTS) / float(ticks)
	var b: TickBudget = canon.rig.session.budget
	var line: String = "BENCH_SERVER rows=%d clients=%d ticks=%d" % [feed.filler.frame.count, ServerCanon.CLIENTS, ticks]
	for p: int in TickBudget.PHASE_COUNT:
		line += " %s=%d/%d" % [TickBudget.NAMES[p], b.percentile_us(p, 0.5), b.percentile_us(p, 0.95)]
	line += " total=%d/%d row12_p95=%d" % [b.percentile_us(TickBudget.TOTAL, 0.5), b.percentile_us(TickBudget.TOTAL, 0.95),
			int(b.export()["row12_p95_us"])]
	var names: PackedStringArray = ["fill", "prepare", "begin_tick", "shots", "assign8"]
	for p: int in ServerFeed.PART_COUNT:
		line += " %s=%d/%d" % [names[p], _q(parts[p], 0.5), _q(parts[p], 0.95)]
	line += " bytes_per_client_tick=%.0f kbps_per_client=%.2f" % [per_client, per_client * 30.0 / 1000.0]
	print(line)
	get_tree().quit(0)


static func _q(a: PackedInt64Array, q: float) -> int:
	if a.is_empty():
		return 0
	var s: PackedInt64Array = a.duplicate()
	s.sort()
	return s[clampi(ceili(q * float(s.size())) - 1, 0, s.size() - 1)]


static func _sum(a: PackedInt64Array) -> int:
	var n: int = 0
	for v: int in a:
		n += v
	return n
