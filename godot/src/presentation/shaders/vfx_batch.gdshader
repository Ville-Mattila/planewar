// vfx_batch: the batched additive effects of `VfxPool` (07 s5.3, ART-43): one MultiMesh per shape draws every live
// effect of that shape with this material. Per instance: COLOR = tint, INSTANCE_CUSTOM = (birth_s, life_s, mode,
// intensity). Growth and fade run here from the pool's `clock`, so a live effect costs no per-frame CPU write.
// mode 0 = swell then shrink, 1 = static size (reduced motion, fade only), 2 = span (stretched basis, no scaling).
// Unshaded, no depth write, no screen or depth texture.
shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, fog_disabled;

#define ML_NO_LIGHT
#include "res://src/presentation/shaders/moon_light.gdshaderinc"

uniform float clock = 0.0;                                   // seconds since the pool went live (set by `VfxPool.update`)
uniform float shrink_fraction : hint_range(0.01, 1.0) = 0.33; // last fraction of the life the effect shrinks away over

uniform float alpha_scale : hint_range(0.0, 1.0) = 1.0;      // global opacity (1 in game; the tint screenshot lowers it so stacked additive layers do not saturate)

varying flat float v_intensity;

void vertex() {
	float t = clamp((clock - INSTANCE_CUSTOM.x) / max(INSTANCE_CUSTOM.y, 0.001), 0.0, 1.0);
	float grow = INSTANCE_CUSTOM.z < 0.5 ? 0.1 + 0.9 * sqrt(t) : 1.0;
	float fade = (INSTANCE_CUSTOM.z > 1.5 || t < 1.0 - shrink_fraction) ? 1.0 : (1.0 - t) / shrink_fraction;
	VERTEX *= grow * fade;
	v_intensity = INSTANCE_CUSTOM.w;
}

void fragment() {
	vec3 c = ml_to_linear(COLOR.rgb) * v_intensity;
	ALBEDO = ml_encode(clamp(c, vec3(0.0), vec3(1.0)));
	ALPHA = clamp(COLOR.a * alpha_scale, 0.0, 1.0);
}
