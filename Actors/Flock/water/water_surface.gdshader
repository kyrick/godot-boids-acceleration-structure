shader_type canvas_item;

// Draws the height field from wave_sim.gdshader as water: lit by the slope of the
// surface, with a refracted caustic pattern underneath. Values above 1 are on purpose
// (HDR) so the highlights bloom.
uniform sampler2D wave : filter_linear, repeat_disable;
uniform vec2 wave_texel = vec2(0.001, 0.002);
uniform float aspect = 1.7778;
uniform float height_scale = 12.0;
uniform vec3 deep_color : source_color = vec3(0.004, 0.03, 0.08);
uniform vec3 shallow_color : source_color = vec3(0.02, 0.2, 0.32);
uniform vec3 light_dir = vec3(-0.45, -0.55, 0.7);

float caustic(vec2 uv, float t) {
	vec2 p = mod(uv * 6.28318, 6.28318) - 250.0;
	vec2 i = p;
	float c = 1.0;
	float inten = 0.005;
	for (int n = 0; n < 5; n++) {
		float tt = t * (1.0 - (3.5 / float(n + 1)));
		i = p + vec2(cos(tt - i.x) + sin(tt + i.y), sin(tt - i.y) + cos(tt + i.x));
		c += 1.0 / length(vec2(p.x / (sin(i.x + tt) / inten), p.y / (cos(i.y + tt) / inten)));
	}
	c /= 5.0;
	c = 1.17 - pow(c, 1.4);
	return pow(abs(c), 8.0);
}

void fragment() {
	vec2 uv = UV;
	float h = texture(wave, uv).r;
	float hl = texture(wave, uv - vec2(wave_texel.x, 0.0)).r;
	float hr = texture(wave, uv + vec2(wave_texel.x, 0.0)).r;
	float hd = texture(wave, uv - vec2(0.0, wave_texel.y)).r;
	float hu = texture(wave, uv + vec2(0.0, wave_texel.y)).r;
	vec2 grad = vec2(hr - hl, hu - hd) * height_scale;
	vec3 n = normalize(vec3(-grad, 1.0));

	vec3 l = normalize(light_dir);
	vec3 half_vec = normalize(l + vec3(0.0, 0.0, 1.0));
	float spec = pow(max(dot(n, half_vec), 0.0), 90.0);

	// the pattern on the bottom, bent by the surface slope
	vec2 floor_uv = vec2(uv.x * aspect, uv.y) * 0.9 + grad * 0.12;
	float ca = caustic(floor_uv, TIME * 0.45 + 23.0);

	float depth = clamp(0.3 + h * 4.0 + length(grad) * 0.7, 0.0, 1.0);
	vec3 col = mix(deep_color, shallow_color, depth);
	col += ca * vec3(0.10, 0.34, 0.42) * 0.8;
	float fres = pow(1.0 - n.z, 3.0);
	col += fres * vec3(0.35, 0.65, 1.0) * 2.5;
	col += spec * vec3(1.0, 0.97, 0.92) * 3.0;
	COLOR = vec4(col, 1.0);
}
