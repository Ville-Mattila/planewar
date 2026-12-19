class_name PipMath extends RefCounted
## UX-15, 06 s5.6: the maths of the 2D picture-in-picture schematic. Pure statics, no Nodes.
## The panel is a north-up azimuthal patch about the focus: screen +x is east, screen +y is south; `radius_m` of ground
## maps to half the panel height.

const PATCH_N: int = 40                  ## texels tall of the cached terrain patch
const SHADE_LO: float = 0.18             ## darkest and brightest grey of the patch
const SHADE_HI: float = 0.42
const REACH: float = 2.1                 ## corner of a 16:9 panel in radii: the `ids_near` search reach
const KIND_SHIP: int = 1                 ## EntityStore.K_SHIP (SimView.def_kind)
const DOT_MASK: int = 7                  ## `ids_near` kind mask: structures (0), ships (1), ground units (2)
const HILL_GAIN: float = 0.03            ## grey added per metre of height step toward the light (hillshade)
const HILL_LIMIT: float = 0.2


## Offset in panel pixels from the panel centre of the point `p` (any length) around the unit `focus`.
static func offset(focus: Vector3, p: Vector3, radius_m: float, half_px: float) -> Vector2:
	if p.length_squared() <= 0.0 or radius_m <= 0.0:
		return Vector2.ZERO
	var f: Basis = Sphere.tangent_frame(focus)
	var d: Vector3 = p.normalized()
	var east: float = d.dot(f.x) * Sphere.PLANET_RADIUS
	var north: float = d.dot(f.y) * Sphere.PLANET_RADIUS
	return Vector2(east, -north) * (half_px / radius_m)


## True when the point lies in the panel rectangle of half extents `half` (a dot beyond it is not drawn).
static func in_panel(off: Vector2, half: Vector2) -> bool:
	return absf(off.x) <= half.x and absf(off.y) <= half.y


## Ground direction under texel (x, y) of the patch: `n` texels tall covering +-radius_m north-south, `n * aspect` wide.
static func patch_dir(focus: Vector3, x: int, y: int, n: int, radius_m: float, aspect: float = 1.0) -> Vector3:
	var f: Basis = Sphere.tangent_frame(focus)
	var w: int = patch_width(n, aspect)
	var u: float = ((float(x) + 0.5) / float(w) * 2.0 - 1.0) * aspect
	var v: float = 1.0 - (float(y) + 0.5) / float(n) * 2.0
	return (focus * Sphere.PLANET_RADIUS + f.x * (u * radius_m) + f.y * (v * radius_m)).normalized()


static func patch_width(n: int, aspect: float) -> int:
	return maxi(roundi(float(n) * aspect), 1)


## Cached terrain patch: heights normalised to their own range, shaded grey. A null terrain gives a flat patch.
static func patch_image(terrain: Terrain, focus: Vector3, radius_m: float, n: int = PATCH_N, aspect: float = 1.0) -> Image:
	var w: int = patch_width(n, aspect)
	var hs: PackedFloat32Array = PackedFloat32Array()
	var _r: int = hs.resize(w * n)
	var lo: float = INF
	var hi: float = -INF
	for y: int in n:
		for x: int in w:
			var h: float = terrain.height_at(patch_dir(focus, x, y, n, radius_m, aspect)) if terrain != null else 0.0
			hs[y * w + x] = h
			lo = minf(lo, h)
			hi = maxf(hi, h)
	var img: Image = Image.create(w, n, false, Image.FORMAT_RGBA8)
	var span: float = maxf(hi - lo, 1.0)
	for y: int in n:
		for x: int in w:
			var h: float = hs[y * w + x]
			var lit: float = hs[maxi(y - 1, 0) * w + maxi(x - 1, 0)]   # light from the north-west
			var g: float = lerpf(SHADE_LO, SHADE_HI, (h - lo) / span) + clampf((h - lit) * HILL_GAIN, -HILL_LIMIT, HILL_LIMIT)
			g = clampf(g, 0.0, 1.0)
			img.set_pixel(x, y, Color(g, g, g * 1.1, 1.0))
	return img


## The label key of a PiP target (`PipCamera.Target`).
static func label_key(target: int) -> StringName:
	match target:
		PipCamera.Target.LAST_ALERT:
			return &"hud.pip.alert"
		PipCamera.Target.PINNED:
			return &"hud.pip.pinned"
	return &"hud.pip.home"
