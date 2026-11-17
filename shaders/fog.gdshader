shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;
// Fog of war: darkens the ground where the player can't see. The texture holds 1 where
// something of theirs can see, 0 where nothing can.

uniform sampler2D vis : filter_linear, repeat_disable;
uniform float strength = 0.62;

void fragment() {
	float v = texture(vis, UV).r;
	ALBEDO = vec3(0.01, 0.02, 0.06);
	ALPHA = (1.0 - v) * strength;
}
