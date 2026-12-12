shader_type canvas_item;
render_mode blend_disabled;

// One step of the 2D wave equation, run in a SubViewport that is never cleared:
// the viewport's own previous contents come back in as `prev`.
// Channel R is the water height now, G the height one step ago.
uniform sampler2D prev : hint_screen_texture, filter_nearest, repeat_disable;
uniform float c2 = 0.3;         // (wave speed)^2 in cells per step; must stay below 0.5
uniform float damping = 0.985;

void fragment() {
	vec2 px = SCREEN_PIXEL_SIZE;
	vec4 s = texture(prev, SCREEN_UV);
	float h = s.r;
	float hp = s.g;
	float lap = texture(prev, SCREEN_UV + vec2(px.x, 0.0)).r
			+ texture(prev, SCREEN_UV - vec2(px.x, 0.0)).r
			+ texture(prev, SCREEN_UV + vec2(0.0, px.y)).r
			+ texture(prev, SCREEN_UV - vec2(0.0, px.y)).r
			- 4.0 * h;
	float hn = (2.0 * h - hp + c2 * lap) * damping;
	COLOR = vec4(clamp(hn, -4.0, 4.0), h, 0.0, 1.0);
}
