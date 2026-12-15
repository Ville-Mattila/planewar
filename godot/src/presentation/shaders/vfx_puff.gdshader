// vfx_puff: alpha-blended camera-facing smoke puffs for the ring-buffer puff MultiMesh (07 s6 `vfx_smoke_trail`,
// `vfx_wreck_smoke`). Additive blending cannot draw dark smoke, so puffs blend normally. Colour and alpha ride in the
// instance colour; unshaded, no depth write, no screen or depth texture.
shader_type spatial;
render_mode blend_mix, unshaded, cull_disabled, depth_draw_never, fog_disabled;

#define ML_NO_LIGHT
#include "res://src/presentation/shaders/moon_light.gdshaderinc"

void vertex() {
	vec3 s = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0] * s.x, INV_VIEW_MATRIX[1] * s.y, INV_VIEW_MATRIX[2] * s.z, MODEL_MATRIX[3]);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float soft = 1.0 - smoothstep(0.35, 1.0, length(p));
	ALBEDO = ml_encode(ml_to_linear(COLOR.rgb));
	ALPHA = COLOR.a * soft;
}
