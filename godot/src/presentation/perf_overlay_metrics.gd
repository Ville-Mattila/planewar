class_name PerfOverlayMetrics extends RefCounted
## Pure reader and formatter for the F3 perf overlay and its web console line (03 s12.1; TA-32). Reads the
## Performance monitors and the frame window; never sim state. Unknown values are -1 and print as "--" (times, fps)
## or "n/a" (static memory, which is 0 in release builds: Memory.get_mem_usage needs DEBUG_ENABLED).
## Monitor meanings: `process` = TIME_PROCESS, `sim` = TIME_PHYSICS_PROCESS (engine: worst of the last second).

const MB_BYTES: float = 1048576.0
const MS_PER_S: float = 1000.0
const LINE_PREFIX: String = "PERF_OVERLAY "
const LEGEND: String = "frame = wall time between frames (avg / worst of the last 1 s); process and sim = engine worst of the last 1 s"


static func read(window: PerfOverlayWindow) -> Dictionary:
	var static_raw: float = Performance.get_monitor(Performance.MEMORY_STATIC)
	# The window's own frames, not the engine counter, which lags a second and counts hidden-overlay time.
	var fps: float = MS_PER_S / window.last_avg_ms if window.windows_done > 0 and window.last_avg_ms > 0.0 else -1.0
	var d: Dictionary = {
		"fps": fps,
		"frame_avg_ms": window.last_avg_ms,
		"frame_worst_ms": window.last_worst_ms,
		"process_ms": Performance.get_monitor(Performance.TIME_PROCESS) * MS_PER_S,
		"sim_ms": Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * MS_PER_S,
		"draw_calls": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"tris": Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
		"static_mb": static_mb(static_raw),
		"video_mb": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / MB_BYTES,
	}
	return d


## Static memory in MB, or -1 (unknown) when the engine counts none (release builds).
static func static_mb(raw_bytes: float) -> float:
	return raw_bytes / MB_BYTES if raw_bytes > 0.0 else -1.0


static func ms_text(v: float) -> String:
	return "--" if v < 0.0 else "%.1f" % v


static func mb_text(v: float) -> String:
	return "n/a" if v < 0.0 else "%.1f MB" % v


static func format_line(m: Dictionary) -> String:
	var fps: float = m["fps"]
	var avg: float = m["frame_avg_ms"]
	var worst: float = m["frame_worst_ms"]
	var process_ms: float = m["process_ms"]
	var sim_ms: float = m["sim_ms"]
	var draw_calls: float = m["draw_calls"]
	var tris: float = m["tris"]
	var static_value: float = m["static_mb"]
	var video_mb: float = m["video_mb"]
	var fps_text: String = "--" if fps < 0.0 else str(roundi(fps))
	return "fps %s | frame avg %s / worst %s ms | process %.2f ms | sim worst %.2f ms | draw %d | tri %d | mem %s static, %s video" % [
		fps_text, ms_text(avg), ms_text(worst), process_ms, sim_ms, roundi(draw_calls), roundi(tris),
		mb_text(static_value), mb_text(video_mb)]


static func console_line(m: Dictionary) -> String:
	return LINE_PREFIX + format_line(m)
