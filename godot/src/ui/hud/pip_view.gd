class_name PipView extends Control
## UX-15, 06 s5.6: the picture-in-picture panel, top-left of the HUD. Draws the `PipCamera` target either as a second 3D
## `SubViewport` (HIGH / MEDIUM) or as the 2D `PipSchematic` (LOW, web-mobile, battery saver, or a runtime fallback); the
## `PipPolicy` decides and latches the fallbacks (main view missing its frame target for 3 s, draw calls over budget).
## The 3D side shares the main `World3D`, has no MSAA and no positional shadows, a coarser mesh LOD and a camera mask that
## drops the VFX layer (particles), and renders only when `PipPolicy.render_due`. A tap emits `tapped`; the host jumps
## (Tactical / Commander) or cycles (Chase). The border flashes 2 Hz for 3 s on a P0/P1 alert in the focus cell.

signal tapped()
signal mode_changed(mode: int)

const VFX_LAYER_BIT: int = 1 << 19        ## VisualInstance3D layer 20: particles, trails, decals (the PiP camera culls it)
const LAYERS_ALL: int = 0xFFFFF
const NEAR_FLOOR_M: float = 1.0

var cam: PipCamera = null
var policy: PipPolicy = null
var terrain: Terrain = null
var team: int = -1
var target_fps: int = 60                  ## the main view's frame target (the tier's), for the 3 s fallback
var view_source: Callable = Callable()    ## () -> SimView, the schematic's dots
var fov_deg: float = 60.0
var renders: int = 0                      ## SubViewport refreshes requested
var last_draw_calls: int = 0              ## PiP viewport draw calls at the last measurement
var peak_draw_calls: int = 0
var compact: bool = false

var viewport: SubViewport = null
var camera3d: Camera3D = null
var schematic: PipSchematic = null

var _tex: TextureRect = null
var _frame: Control = null
var _shown: int = -1
var _dirty: bool = true
var _measure: bool = false
var _lit: bool = false
var _focus: Vector3 = Vector3.ZERO


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	viewport = SubViewport.new()
	viewport.msaa_3d = Viewport.MSAA_DISABLED
	viewport.positional_shadow_atlas_size = 0
	viewport.use_debanding = false
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(viewport)
	camera3d = Camera3D.new()
	camera3d.cull_mask = LAYERS_ALL & ~VFX_LAYER_BIT
	camera3d.far = CamMath.FAR_PLANE
	viewport.add_child(camera3d)
	_tex = TextureRect.new()
	_tex.texture = viewport.get_texture()
	_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_tex.stretch_mode = TextureRect.STRETCH_SCALE
	_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tex.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_tex)
	schematic = PipSchematic.new()
	schematic.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(schematic)
	_frame = Control.new()
	_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_frame)
	var _d: int = _frame.draw.connect(_draw_frame)
	camera3d.current = true
	if policy != null:
		apply_policy()


## Wires the camera state and policy (call before or after adding to the tree).
func bind(p_cam: PipCamera, p_policy: PipPolicy, p_terrain: Terrain, p_team: int) -> void:
	cam = p_cam
	policy = p_policy
	terrain = p_terrain
	team = p_team
	if viewport != null:
		apply_policy()


## The profile changes the panel size in du (06 s4.4, s4.5).
func set_profile(p: UiScale.Profile) -> void:
	compact = p == UiScale.Profile.COMPACT
	if policy != null:
		var du: Vector2 = policy.panel_du(compact)
		custom_minimum_size = du   # first, so a smaller profile can shrink the panel
		size = du


## Pushes the policy's texture size and LOD bias into the viewport; the host calls it again on a tier change.
func apply_policy() -> void:
	viewport.size = policy.px
	var main_lod: float = get_viewport().mesh_lod_threshold if is_inside_tree() else 1.0
	viewport.mesh_lod_threshold = main_lod * policy.lod_bias
	schematic.radius_m = cam.cell_radius_m if cam != null else schematic.radius_m
	schematic.terrain = terrain
	set_profile(UiScale.Profile.COMPACT if compact else UiScale.Profile.REGULAR)
	_shown = -1
	_dirty = true


func _process(delta: float) -> void:
	if cam == null or policy == null or viewport == null:
		return
	cam.update(delta)
	policy.feed_frame(delta, target_fps)
	var m: int = policy.mode()
	if m != _shown:
		_show_mode(m)
	var f: Vector3 = cam.focus_dir()
	if f.distance_squared_to(_focus) > 0.0:
		_focus = f
		_dirty = true
	if m == PipPolicy.Mode.RENDER_3D:
		_step_3d(delta)
	else:
		_step_2d(delta)
	var lit: bool = cam.flash_lit()
	if lit != _lit or cam.is_flashing():
		_lit = lit
		_frame.queue_redraw()


func _show_mode(m: int) -> void:
	_shown = m
	var d3: bool = m == PipPolicy.Mode.RENDER_3D
	_tex.visible = d3
	schematic.visible = not d3
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_dirty = true
	_frame.queue_redraw()
	mode_changed.emit(m)


func _step_3d(delta: float) -> void:
	if _measure:
		_measure = false
		last_draw_calls = int(RenderingServer.viewport_get_render_info(viewport.get_viewport_rid(),
				RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME))
		peak_draw_calls = maxi(peak_draw_calls, last_draw_calls)
		policy.feed_draw_calls(last_draw_calls)
		if policy.mode() != PipPolicy.Mode.RENDER_3D:
			return
	if policy.render_due(delta) or _dirty:
		_dirty = false
		var g: float = terrain.height_at(_focus) if terrain != null else 0.0
		camera3d.global_transform = cam.pose(g)
		camera3d.fov = fov_deg
		camera3d.near = maxf(CamMath.near_plane(cam.altitude_m), NEAR_FLOOR_M)
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		renders += 1
		_measure = true


func _step_2d(delta: float) -> void:
	if policy.schematic_due(delta) or _dirty:
		_dirty = false
		schematic.set_focus(_focus)
		var v: SimView = null
		if view_source.is_valid():
			var r: Variant = view_source.call()
			if r is SimView:
				v = r
		schematic.refresh(v, team)


func _gui_input(event: InputEvent) -> void:
	var press: bool = false
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		press = mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT
	elif event is InputEventScreenTouch:
		press = (event as InputEventScreenTouch).pressed
	if press:
		accept_event()
		tapped.emit()


func _draw_frame() -> void:
	var r: Rect2 = Rect2(Vector2.ZERO, size)
	var lit: bool = cam != null and cam.flash_lit()
	_frame.draw_rect(r, UiTokens.UI_DANGER if lit else UiTokens.UI_LINE, false, 3.0 if lit else 1.0)
	if cam == null:
		return
	var font: Font = get_theme_default_font()
	var label: String = tr(PipMath.label_key(cam.target))
	if cam.target == PipCamera.Target.LAST_ALERT:
		label += " %d" % ceili(cam.alert_remaining())
	_frame.draw_string(font, Vector2(4.0, 12.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, UiTokens.UI_TEXT)
