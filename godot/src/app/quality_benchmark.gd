class_name QualityBenchmark extends Node
## TA-31: 03 s13's 2 s micro-benchmark, hosted inside 06's pre-warm window (APP-01 adds this node to the boot
## scene while the VFX pre-warm runs). Per frame it builds `BUILDS_PER_FRAME` of 20 depth-5 planet chunks
## (cycling) and draws 400 icon instances into its own SubViewport (the main window size, so fill cost counts);
## the per-frame cost is `max(work_ms + render cpu_ms, render gpu_ms)`, not the vsync-capped frame delta, so a fast
## machine on a 60 Hz display still reads far below 12 ms. 06 s9.3's p90 rule decides (`QualitySelector`).
## `step(delta)` is the whole run (`_process` calls it), so tests drive it with a fixed delta and a work stub.

signal finished(p90_ms: float, samples: int)

const WINDOW_S: float = 2.0
const CHUNK_COUNT: int = 20
const CHUNK_DEPTH: int = 5
const ICON_COUNT: int = 400
const BUILDS_PER_FRAME: int = 2     ## the LOW tier's chunk build rate (03 s13): the least a device must sustain
const WARMUP_FRAMES: int = 3        ## shader / pipeline compile hitches of the first frames are not the device
const ICON_SIZE_M: float = 40.0
const ICON_SPREAD_M: float = 600.0
const VIEW_DIST_M: float = 900.0
const MIN_SAMPLES: int = 1
const MIN_VIEWPORT_PX: int = 2

var elapsed_s: float = 0.0
var samples: PackedFloat32Array = PackedFloat32Array()
var result_p90_ms: float = -1.0     ## set when finished
var work_override: Callable = Callable()   ## test seam: Callable() -> float, ms of work this frame instead of the real one

var _running: bool = false
var _mesher: ChunkMesher = null
var _nodes: Array[ChunkNode] = []
var _next_chunk: int = 0
var _viewport: SubViewport = null
var _icons: IconPool = null
var _vp_rid: RID = RID()
var _frame: int = 0


## Starts a run on `terrain` (a flat `Terrain.new()` when no map is loaded yet). `with_viewport` false skips the
## SubViewport (headless tests).
func begin(terrain: Terrain, with_viewport: bool = true) -> void:
	elapsed_s = 0.0
	samples = PackedFloat32Array()
	result_p90_ms = -1.0
	_frame = 0
	_next_chunk = 0
	_mesher = ChunkMesher.new(terrain, CHUNK_DEPTH)
	_nodes.clear()
	var side: int = 1 << CHUNK_DEPTH
	for k: int in CHUNK_COUNT:
		_nodes.append(ChunkNode.make(k % ProjectilePools.FACES, CHUNK_DEPTH, (k * 7 + 3) % side, (k * 11 + 5) % side, 0.0, 0.0))
	if with_viewport:
		_make_viewport()
	_running = true


func is_running() -> bool:
	return _running


func _process(delta: float) -> void:
	step(delta)


## One frame of the run; finishes (and frees its viewport) once the next frame would pass WINDOW_S.
func step(delta: float) -> void:
	if not _running:
		return
	if elapsed_s + delta > WINDOW_S:
		_finish()
		return
	elapsed_s += delta
	_frame += 1
	var t0: int = Time.get_ticks_usec()
	_work()
	var work_ms: float = float(Time.get_ticks_usec() - t0) * 0.001
	if work_override.is_valid():
		var w: Variant = work_override.call()
		work_ms = Def.num(w)
	var _a: bool = samples.append(maxf(work_ms + _render_cpu_ms(), _render_gpu_ms()))


## Builds the frame's chunks and refills the icon pool (the caller times it).
func _work() -> void:
	for i: int in BUILDS_PER_FRAME:
		var arrays: Array = _mesher.build_arrays(_nodes[_next_chunk])
		_next_chunk = (_next_chunk + 1) % CHUNK_COUNT
		if arrays.is_empty():
			break
	if _icons != null:
		_icons.begin()
		for k: int in ICON_COUNT:
			var a: float = float(k) * TAU / float(ICON_COUNT)
			var r: float = ICON_SPREAD_M * (0.25 + 0.75 * float(k % 8) / 8.0)
			var _ok: bool = _icons.add(Vector3(cos(a) * r, sin(a) * r * 0.5, -VIEW_DIST_M), ICON_SIZE_M, Color.WHITE, k % 3)
		_icons.commit()


func _finish() -> void:
	_running = false
	var s: PackedFloat32Array = samples
	if s.size() > WARMUP_FRAMES + MIN_SAMPLES:
		s = s.slice(WARMUP_FRAMES)
	result_p90_ms = QualitySelector.p90(s) if s.size() >= MIN_SAMPLES else INF
	if _viewport != null:
		RenderingServer.viewport_set_measure_render_time(_vp_rid, false)
		_viewport.queue_free()
		_viewport = null
		_icons = null
	finished.emit(result_p90_ms, s.size())


func _make_viewport() -> void:
	_viewport = SubViewport.new()
	_viewport.size = Vector2i(MIN_VIEWPORT_PX, MIN_VIEWPORT_PX)
	if is_inside_tree():
		var win: Vector2i = Vector2i(get_viewport().get_visible_rect().size)
		_viewport.size = Vector2i(maxi(win.x, MIN_VIEWPORT_PX), maxi(win.y, MIN_VIEWPORT_PX))
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_viewport.transparent_bg = false
	var cam: Camera3D = Camera3D.new()
	cam.current = true
	_viewport.add_child(cam)
	_icons = IconPool.new()
	_icons.setup_icons(ICON_COUNT)
	_viewport.add_child(_icons)
	add_child(_viewport)
	_vp_rid = _viewport.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(_vp_rid, true)


func _render_cpu_ms() -> float:
	return RenderingServer.viewport_get_measured_render_time_cpu(_vp_rid) if _vp_rid.is_valid() else 0.0


func _render_gpu_ms() -> float:
	return RenderingServer.viewport_get_measured_render_time_gpu(_vp_rid) if _vp_rid.is_valid() else 0.0
