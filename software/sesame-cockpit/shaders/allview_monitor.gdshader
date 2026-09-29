// All-view monitor: the inside of the pod sphere. Mostly see-through, with a
// latitude/longitude panel grid, a bright horizon line and heading ticks.
shader_type spatial;
render_mode unshaded, cull_front, blend_mix, depth_draw_never, shadows_disabled;

uniform vec4 tint : source_color = vec4(0.06, 0.18, 0.28, 0.06);
uniform vec4 line_color : source_color = vec4(0.35, 0.85, 1.0, 0.2);
uniform float grid_deg = 15.0;

varying vec3 local_dir;

void vertex() {
	local_dir = VERTEX;
}

// 1 on a line every `spacing` degrees, fading out over `width` degrees.
float grid_line(float deg, float spacing, float width) {
	float offset = abs(fract(deg / spacing + 0.5) - 0.5) * spacing;
	return 1.0 - smoothstep(0.0, width, offset);
}

void fragment() {
	vec3 d = normalize(local_dir);
	float lat = degrees(asin(clamp(d.y, -1.0, 1.0)));
	float lon = degrees(atan(d.x, -d.z));
	float lines = max(grid_line(lat, grid_deg, 0.12),
		grid_line(lon, grid_deg, 0.12) * (1.0 - step(75.0, abs(lat))));
	float horizon = 1.0 - smoothstep(0.0, 0.2, abs(lat));
	float ticks = grid_line(lon, 5.0, 0.12) * (1.0 - step(1.2, abs(lat - 1.5)));
	// Darker toward the bottom, like the seams of a monitor wall.
	float shade = smoothstep(-80.0, -20.0, lat);
	float a = max(max(lines, ticks), horizon);
	ALBEDO = mix(tint.rgb, line_color.rgb, a);
	ALPHA = mix(tint.a * 3.0, tint.a, shade) + a * line_color.a;
}
