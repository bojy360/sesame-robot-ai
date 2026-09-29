// Radar screen: rotating sweep with a fading trail, range rings and a cross.
shader_type spatial;
render_mode unshaded;

uniform vec4 color : source_color = vec4(0.25, 1.0, 0.55, 1.0);

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float inside = step(r, 1.0);
	float angle = atan(p.y, p.x);
	float sweep = mod(TIME * 1.6, TAU);
	float behind = mod(sweep - angle + TAU, TAU);
	float trail = exp(-behind * 2.2);
	float rings = step(0.94, fract(r * 3.0));
	float cross_lines = step(abs(p.x), 0.008) + step(abs(p.y), 0.008);
	float edge = smoothstep(0.95, 0.99, r);
	// A few fixed blips lit by the sweep.
	float blips = 0.0;
	blips += (1.0 - smoothstep(0.0, 0.05, distance(p, vec2(0.35, 0.42)))) * exp(-mod(sweep - 0.88 + TAU, TAU));
	blips += (1.0 - smoothstep(0.0, 0.04, distance(p, vec2(-0.5, -0.2)))) * exp(-mod(sweep - 3.52 + TAU, TAU));
	float light = 0.07 + trail * 0.8 + rings * 0.3 + cross_lines * 0.25 + edge * 0.7 + blips * 1.5;
	ALBEDO = color.rgb * light * inside;
}
