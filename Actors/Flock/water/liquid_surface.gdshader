shader_type canvas_item;

// Shades a "liquid field" as liquid. Every boid adds a soft blob to the field (a hidden
// viewport): R = density, G/B = density-weighted colour direction (cos, sin of the boid's
// colour angle), so G/B average out into the local flock colour. Where the density passes `iso`
// there is liquid; the field's slope gives the surface normal. One shader, two looks:
// small high-iso beads (droplets) or a big smooth body of liquid (fluid), set by the uniforms.
uniform sampler2D field : filter_linear, repeat_disable;
uniform vec2 field_texel = vec2(0.001, 0.002);
uniform float aspect = 1.7778;

uniform float iso = 0.35;          // density where the liquid surface is
uniform float slope = 10.0;        // how steep the surface looks (normal strength)
uniform float height_rate = 1.0;   // surface height = 1 - exp(-density * rate): thick liquid levels off
uniform float thick_rate = 0.3;    // how quickly liquid reaches full depth (for colour absorption)
uniform float shadow_amount = 0.5; // soft shadow the liquid casts on the floor
uniform float gloss = 120.0;       // specular sharpness
uniform float spec_power = 3.0;
uniform float tint = 0.55;         // how much of the flock colour the liquid carries
uniform float absorb = 0.0;        // thicker liquid is darker/more saturated
uniform float rim = 0.35;          // darkening at the thin edge (meniscus)
uniform float rim_width = 0.25;
uniform float refract_amount = 0.05;
uniform float foam_at = 5.0;       // density where it turns to white froth
uniform float foam_amount = 0.8;
uniform float saturation = 0.8;
uniform float value = 0.95;
uniform vec3 bg_dark : source_color = vec3(0.006, 0.01, 0.018);
uniform vec3 bg_light : source_color = vec3(0.02, 0.05, 0.08);
uniform vec3 caustic_color : source_color = vec3(0.04, 0.10, 0.14);
uniform float caustic_scale = 0.9;
uniform vec3 light_dir = vec3(-0.45, -0.55, 0.7);

vec3 hsv2rgb(vec3 c) {
	vec4 K = vec4(1.0, 2.0 / 3.0, 1.0 / 3.0, 3.0);
	vec3 p = abs(fract(c.xxx + K.xyz) * 6.0 - K.www);
	return c.z * mix(K.xxx, clamp(p - K.xxx, 0.0, 1.0), c.y);
}

float caustic(vec2 uv, float t) {
	vec2 p = mod(uv * 6.28318, 6.28318) - 250.0;
	vec2 i = p;
	float c = 1.0;
	float inten = 0.005;
	for (int n = 0; n < 4; n++) {
		float tt = t * (1.0 - (3.5 / float(n + 1)));
		i = p + vec2(cos(tt - i.x) + sin(tt + i.y), sin(tt - i.y) + cos(tt + i.x));
		c += 1.0 / length(vec2(p.x / (sin(i.x + tt) / inten), p.y / (cos(i.y + tt) / inten)));
	}
	c /= 4.0;
	c = 1.17 - pow(c, 1.4);
	return pow(abs(c), 8.0);
}

vec3 background(vec2 uv, vec2 shift) {
	vec2 buv = vec2(uv.x * aspect, uv.y) * caustic_scale + shift;
	float ca = caustic(buv, TIME * 0.35 + 23.0);
	vec3 base = mix(bg_dark, bg_light, 0.5 + 0.5 * sin(uv.x * 2.3 + uv.y * 1.7));
	return base + ca * caustic_color;
}

void fragment() {
	vec2 uv = UV;
	vec4 f = texture(field, uv);
	float d = f.r;

	float dl = 1.0 - exp(-texture(field, uv - vec2(field_texel.x, 0.0)).r * height_rate);
	float dr = 1.0 - exp(-texture(field, uv + vec2(field_texel.x, 0.0)).r * height_rate);
	float dd = 1.0 - exp(-texture(field, uv - vec2(0.0, field_texel.y)).r * height_rate);
	float du = 1.0 - exp(-texture(field, uv + vec2(0.0, field_texel.y)).r * height_rate);
	vec2 grad = vec2(dr - dl, du - dd) * slope;
	vec3 n = normalize(vec3(-grad, 1.0));

	vec3 bg = background(uv, vec2(0.0));
	// a soft shadow, cast down and to the right
	float shadow = smoothstep(iso * 0.4, iso * 1.2, texture(field, uv - vec2(0.004, 0.006)).r);
	bg *= 1.0 - shadow * shadow_amount;
	float aa = max(fwidth(d), 0.0005);
	float mask = smoothstep(iso - aa, iso + aa, d);
	if (mask <= 0.0) {
		COLOR = vec4(bg, 1.0);
	} else {
		float thick = 1.0 - exp(-max(d - iso, 0.0) * thick_rate);
		float hue = (atan(f.b, f.g) + 3.14159265) / 6.2831853;
		vec3 flock = hsv2rgb(vec3(hue, saturation, value));

		vec3 seen = background(uv, n.xy * refract_amount);          // the floor, bent by the surface
		vec3 body = mix(seen, flock, tint);
		body *= exp(-thick * absorb);                                // thick liquid is deeper
		body = mix(body, flock * 0.9, clamp(thick * absorb * 0.5, 0.0, 0.6));

		// thin edge is darker, with a bright rim light on the lit side
		float edge = smoothstep(iso, iso + rim_width, d);
		body *= mix(1.0 - rim, 1.0, edge);

		vec3 l = normalize(light_dir);
		vec3 h = normalize(l + vec3(0.0, 0.0, 1.0));
		float spec = pow(max(dot(n, h), 0.0), gloss) * spec_power;
		float fres = pow(1.0 - n.z, 3.0);
		vec3 col = body + spec * vec3(1.0, 0.97, 0.92) + fres * flock * 1.2;

		// froth where it is very dense
		float foam = smoothstep(foam_at, foam_at * 1.6, d) * foam_amount;
		col = mix(col, vec3(1.0, 1.0, 1.05) * (0.8 + 0.5 * n.z), foam);

		COLOR = vec4(mix(bg, col, mask), 1.0);
	}
}
