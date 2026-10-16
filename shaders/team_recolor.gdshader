// Draws a model's texture, repainting one accent hue range in the team colour.
// Used for the KayKit characters: their trim, cloth, hood or robe becomes the owner's colour
// while skin, leather, wood and steel keep their original colours.
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform vec3 team_color : source_color = vec3(0.25, 0.5, 0.9);
// Accent hue range in 0..1 (may wrap around red: min > max).
uniform float hue_min = 0.9;
uniform float hue_max = 1.0;
uniform float min_saturation = 0.3;
uniform float roughness = 0.85;

vec3 rgb2hsv(vec3 c) {
	vec4 k = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
	vec4 p = mix(vec4(c.bg, k.wz), vec4(c.gb, k.xy), step(c.b, c.g));
	vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
	float d = q.x - min(q.w, q.y);
	float e = 1.0e-10;
	return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + e)), d / (q.x + e), q.x);
}

vec3 hsv2rgb(vec3 c) {
	vec3 p = abs(fract(c.xxx + vec3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
	return c.z * mix(vec3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
}

void fragment() {
	vec4 src = texture(albedo_tex, UV);
	// Compare hues in sRGB space, where they match what an artist sees.
	vec3 srgb = pow(src.rgb, vec3(1.0 / 2.2));
	vec3 hsv = rgb2hsv(srgb);
	bool in_range = hue_min <= hue_max
		? (hsv.x >= hue_min && hsv.x <= hue_max)
		: (hsv.x >= hue_min || hsv.x <= hue_max);
	vec3 col = src.rgb;
	if (in_range && hsv.y >= min_saturation) {
		vec3 team = rgb2hsv(pow(team_color, vec3(1.0 / 2.2)));
		vec3 repainted = hsv2rgb(vec3(team.x, max(team.y, 0.4), clamp(team.z * hsv.z / 0.8, 0.0, 1.0)));
		col = pow(repainted, vec3(2.2));
	}
	ALBEDO = col;
	ROUGHNESS = roughness;
}
