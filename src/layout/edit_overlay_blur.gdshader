shader_type canvas_item;

uniform sampler2D screen_texture : hint_screen_texture, filter_linear_mipmap;
uniform float radius_px = 9.0;
uniform vec4 tint : source_color = vec4(0.0, 0.0, 0.0, 0.35);

const int TAPS = 3;


void fragment() {
	// This rect in screen UV, so samples never reach into neighbouring panels.
	vec2 rect_scale = vec2(dFdx(SCREEN_UV.x) / dFdx(UV.x), dFdy(SCREEN_UV.y) / dFdy(UV.y));
	vec2 rect_a = SCREEN_UV - UV * rect_scale;
	vec2 rect_b = rect_a + rect_scale;
	vec2 rect_min = min(rect_a, rect_b) + SCREEN_PIXEL_SIZE * 0.5;
	vec2 rect_max = max(rect_a, rect_b) - SCREEN_PIXEL_SIZE * 0.5;

	float tap_step_px = radius_px / float(TAPS);
	vec2 tap_step = SCREEN_PIXEL_SIZE * tap_step_px;
	// A mip level as wide as the tap spacing fills the gaps between taps, which would show as banding.
	float mip_level = log2(max(tap_step_px, 1.0));
	float sigma = float(TAPS) * 0.5;
	vec3 sum = vec3(0.0);
	float weight_sum = 0.0;
	for (int x = -TAPS; x <= TAPS; x++) {
		for (int y = -TAPS; y <= TAPS; y++) {
			float weight = exp(-float(x * x + y * y) / (2.0 * sigma * sigma));
			vec2 uv = clamp(SCREEN_UV + vec2(float(x), float(y)) * tap_step, rect_min, rect_max);
			sum += textureLod(screen_texture, uv, mip_level).rgb * weight;
			weight_sum += weight;
		}
	}

	COLOR = vec4(mix(sum / weight_sum, tint.rgb, tint.a), 1.0);
}
