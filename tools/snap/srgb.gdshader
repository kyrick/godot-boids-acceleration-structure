shader_type canvas_item;
// linear -> sRGB, for snapshots of HDR viewports
void fragment() {
	vec3 lin = max(texture(TEXTURE, UV).rgb, vec3(0.0));
	vec3 srgb = mix(lin * 12.92, 1.055 * pow(lin, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), lin));
	COLOR = vec4(clamp(srgb, 0.0, 1.0), 1.0);
}
