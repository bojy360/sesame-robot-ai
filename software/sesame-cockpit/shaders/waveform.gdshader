// Telemetry screen: a moving waveform over a faint grid.
shader_type spatial;
render_mode unshaded;

uniform vec4 color : source_color = vec4(1.0, 0.62, 0.15, 1.0);
uniform float speed = 3.0;

void fragment() {
	vec2 uv = UV;
	float wave = 0.5 + 0.22 * sin(uv.x * 17.0 + TIME * speed) * sin(uv.x * 4.3 - TIME * speed * 0.4);
	float line = 1.0 - smoothstep(0.0, 0.025, abs(uv.y - wave));
	float grid = step(0.96, fract(uv.x * 8.0)) + step(0.93, fract(uv.y * 4.0));
	ALBEDO = color.rgb * (0.05 + line + grid * 0.12);
}
