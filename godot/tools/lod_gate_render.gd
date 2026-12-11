extends SceneTree
# ART-36 (docs/07 s4.6): renders LOD0 and every generated LOD of each asset at the LOD's switch distance, unshaded white on
# black, and writes the silhouettes (bit-packed, base64) to a JSON file. tools/art/lod_gate.py computes the IoU and the report.
# Needs a real renderer (not --headless): xvfb-run + llvmpipe in CI, one short windowed run locally.
#   godot --path godot --rendering-driver opengl3 -s res://tools/lod_gate_render.gd -- --out=/abs/masks.json \
#       [--glb=/abs/a.glb ...] [--selftest] [--threshold-px=1.0]
# LODs are regenerated with ImporterMesh.generate_lods using the import defaults (normal merge 25 deg, split 60 deg), which is
# what the committed .glb.import asks for (meshes/generate_lods=true). Far meshes (<Pascal>Far) are not Godot LODs and are skipped.

const RES: int = 256
const FOV_DEG: float = 60.0
const MERGE_ANGLE_DEG: float = 25.0
const SPLIT_ANGLE_DEG: float = 60.0

class Part:
	var mesh: ArrayMesh
	var xf: Transform3D

	func _init(m: ArrayMesh, t: Transform3D) -> void:
		mesh = m
		xf = t


var _threshold_px: float = 1.0
var _viewport: SubViewport
var _camera: Camera3D
var _holder: Node3D
var _white: StandardMaterial3D


## Distance at which Godot switches to a LOD whose simplification error is `lod_size` (m): the error projects to
## `threshold_px` pixels (07 s4.6, rendering/mesh_lod/lod_change/threshold_pixels). Mirrors lod_gate.switch_distance().
static func switch_distance(lod_size: float, threshold_px: float, res: int, fov_deg: float) -> float:
	var focal_px: float = float(res) / (2.0 * tan(deg_to_rad(fov_deg) * 0.5))
	return lod_size * focal_px / maxf(threshold_px, 0.001)


## Camera distance for a model of size `extent` (AABB size): never inside the bounding sphere, however small `lod_size` is.
## Mirrors lod_gate.clamp_distance().
static func clamp_distance(dist: float, extent: Vector3) -> float:
	return maxf(dist, extent.length() * 0.5 * 1.05)


## Row-major 1 bit per pixel, MSB first, rows padded to nothing (res * res is a multiple of 8). Mirrors lod_gate.unpack_mask().
static func pack_mask(img: Image) -> PackedByteArray:
	var w: int = img.get_width()
	var h: int = img.get_height()
	var out: PackedByteArray = PackedByteArray()
	var _r: int = out.resize((w * h) >> 3)
	for y: int in h:
		for x: int in w:
			if img.get_pixel(x, y).r > 0.5:
				var bit: int = y * w + x
				out[bit >> 3] = out[bit >> 3] | (0x80 >> (bit & 7))
	return out


func _initialize() -> void:
	await _run()


func _run() -> void:
	var out_path: String = ""
	var glbs: PackedStringArray = PackedStringArray()
	var selftest: bool = false
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out_path = a.substr(6)
		elif a.begins_with("--glb="):
			var _ok: bool = glbs.append(a.substr(6))
		elif a.begins_with("--threshold-px="):
			_threshold_px = a.substr(15).to_float()
		elif a == "--selftest":
			selftest = true
	if out_path.is_empty():
		printerr("lod_gate_render: usage: -- --out=/abs/masks.json [--glb=/abs/a.glb ...] [--selftest] [--threshold-px=1.0]")
		quit(2)
		return
	_setup()
	var assets: Array[Dictionary] = []
	if selftest:
		assets.append(await _asset("selftest_sphere", _sphere_parts()))
	for path: String in glbs:
		var meshes: Array[Part] = _glb_parts(path)
		if meshes.is_empty():
			printerr("%s: no renderable meshes (or not a readable glb)" % path)
			quit(1)
			return
		assets.append(await _asset(path.get_file().get_basename(), meshes))
	var doc: Dictionary = {"version": 1, "res": RES, "fov_deg": FOV_DEG, "threshold_px": _threshold_px, "assets": assets}
	var f: FileAccess = FileAccess.open(out_path, FileAccess.WRITE)
	if f == null:
		printerr("lod_gate_render: cannot write %s" % out_path)
		quit(1)
		return
	var _w: bool = f.store_string(JSON.stringify(doc))
	f.close()
	print("lod_gate_render: %d assets -> %s" % [assets.size(), out_path])
	quit(0)


func _setup() -> void:
	_viewport = SubViewport.new()
	_viewport.size = Vector2i(RES, RES)
	_viewport.own_world_3d = true
	_viewport.msaa_3d = Viewport.MSAA_DISABLED
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	var we: WorldEnvironment = WorldEnvironment.new()
	we.environment = env
	_viewport.add_child(we)
	_camera = Camera3D.new()
	_camera.fov = FOV_DEG
	_camera.near = 0.01
	_camera.far = 100000.0
	_viewport.add_child(_camera)
	_holder = Node3D.new()
	_viewport.add_child(_holder)
	root.add_child(_viewport)
	_white = StandardMaterial3D.new()
	_white.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_white.albedo_color = Color.WHITE
	_white.cull_mode = BaseMaterial3D.CULL_DISABLED


## Returns {id, tris0, lods:[{lod, lod_size, distance, tris, mask, ref}]}.
func _asset(id: String, meshes: Array[Part]) -> Dictionary:
	var imps: Array[ImporterMesh] = []
	var tris0: int = 0
	for p: Part in meshes:
		var m: ArrayMesh = p.mesh
		var imp: ImporterMesh = ImporterMesh.new()
		for s: int in m.get_surface_count():
			var arrays: Array = m.surface_get_arrays(s)
			imp.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays)
			tris0 += _tri_count(arrays)
		imp.generate_lods(deg_to_rad(MERGE_ANGLE_DEG), deg_to_rad(SPLIT_ANGLE_DEG), [])
		imps.append(imp)
	var max_lods: int = 0
	for imp: ImporterMesh in imps:
		for s: int in imp.get_surface_count():
			max_lods = maxi(max_lods, imp.get_surface_lod_count(s))
	var aabb: AABB = _aabb(meshes)
	var lods: Array[Dictionary] = []
	for lod: int in range(1, max_lods + 1):
		var size: float = INF
		var tris: int = 0
		var lod_meshes: Array[Part] = []
		for i: int in imps.size():
			var res_mesh: ArrayMesh = ArrayMesh.new()
			var imp: ImporterMesh = imps[i]
			for s: int in imp.get_surface_count():
				var arrays: Array = imp.get_surface_arrays(s).duplicate()
				var n: int = imp.get_surface_lod_count(s)
				if n > 0:
					var k: int = mini(lod, n) - 1
					size = minf(size, imp.get_surface_lod_size(s, k))
					arrays[Mesh.ARRAY_INDEX] = imp.get_surface_lod_indices(s, k)
				tris += _tri_count(arrays)
				res_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			lod_meshes.append(Part.new(res_mesh, meshes[i].xf))
		var dist: float = clamp_distance(switch_distance(size, _threshold_px, RES, FOV_DEG), aabb.size)
		var ref_mask: PackedByteArray = await _render(meshes, aabb, dist)
		var lod_mask: PackedByteArray = await _render(lod_meshes, aabb, dist)
		lods.append({"lod": lod, "lod_size": size, "distance": dist, "tris": tris,
			"mask": Marshalls.raw_to_base64(lod_mask), "ref": Marshalls.raw_to_base64(ref_mask)})
	return {"id": id, "tris0": tris0, "lods": lods}


func _render(meshes: Array[Part], aabb: AABB, dist: float) -> PackedByteArray:
	for c: Node in _holder.get_children():
		_holder.remove_child(c)
		c.queue_free()
	for p: Part in meshes:
		var mi: MeshInstance3D = MeshInstance3D.new()
		mi.mesh = p.mesh
		mi.transform = p.xf
		mi.material_override = _white
		_holder.add_child(mi)
	var center: Vector3 = aabb.get_center()
	_camera.position = center + Vector3(0.0, 0.0, dist)
	_camera.look_at_from_position(_camera.position, center, Vector3.UP)
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	return pack_mask(_viewport.get_texture().get_image())


func _aabb(meshes: Array[Part]) -> AABB:
	var box: AABB = AABB()
	var first: bool = true
	for p: Part in meshes:
		var b: AABB = p.xf * p.mesh.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box


static func _tri_count(arrays: Array) -> int:
	return floori(float(_index_count(arrays)) / 3.0)


static func _index_count(arrays: Array) -> int:
	if arrays[Mesh.ARRAY_INDEX] == null:
		var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		return v.size()
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	return idx.size()


func _glb_parts(path: String) -> Array[Part]:
	var doc: GLTFDocument = GLTFDocument.new()
	var state: GLTFState = GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		return []
	var scene: Node = doc.generate_scene(state)
	var out: Array[Part] = []
	_collect(scene, Transform3D.IDENTITY, out)
	scene.free()
	return out


func _collect(n: Node, parent_xf: Transform3D, out: Array[Part]) -> void:
	var xf: Transform3D = parent_xf
	if n is Node3D:
		xf = parent_xf * (n as Node3D).transform
	if n is MeshInstance3D and (n as MeshInstance3D).mesh is ArrayMesh and not n.name.ends_with("Far"):
		out.append(Part.new((n as MeshInstance3D).mesh as ArrayMesh, xf))
	for c: Node in n.get_children():
		_collect(c, xf, out)


func _sphere_parts() -> Array[Part]:
	var sm: SphereMesh = SphereMesh.new()
	sm.radius = 5.0
	sm.height = 10.0
	sm.radial_segments = 48
	sm.rings = 24
	var am: ArrayMesh = ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sm.get_mesh_arrays())
	return [Part.new(am, Transform3D.IDENTITY)]
