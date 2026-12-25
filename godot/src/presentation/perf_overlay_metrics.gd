class_name PerfOverlayMetrics extends RefCounted
## Pure reader and formatter for the F3 perf overlay and its web console line (03 s12.1; TA-32). Reads the
## Performance monitors only, never sim state. Byte counts become MB with MB_BYTES; times become ms with MS_PER_S.

const MB_BYTES: float = 1048576.0
const MS_PER_S: float = 1000.0
const LINE_PREFIX: String = "PERF_OVERLAY "


static func read() -> Dictionary:
	var d: Dictionary = {
		"fps": Performance.get_monitor(Performance.TIME_FPS),
		"frame_ms": Performance.get_monitor(Performance.TIME_PROCESS) * MS_PER_S,
		"sim_ms": Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * MS_PER_S,
		"draw_calls": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"tris": Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
		"static_mb": Performance.get_monitor(Performance.MEMORY_STATIC) / MB_BYTES,
		"video_mb": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / MB_BYTES,
	}
	return d


static func format_line(m: Dictionary) -> String:
	var fps: float = m["fps"]
	var frame_ms: float = m["frame_ms"]
	var sim_ms: float = m["sim_ms"]
	var draw_calls: float = m["draw_calls"]
	var tris: float = m["tris"]
	var static_mb: float = m["static_mb"]
	var video_mb: float = m["video_mb"]
	return "fps %d | frame %.2f ms | sim %.2f ms | draw %d | tri %d | mem %.1f MB static, %.1f MB video" % [
		roundi(fps), frame_ms, sim_ms, roundi(draw_calls), roundi(tris), static_mb, video_mb]


static func console_line(m: Dictionary) -> String:
	return LINE_PREFIX + format_line(m)
