shader_type spatial;
render_mode unshaded, cull_back;

// Open Tactical Lab — trivial warm-up material.
// Rendered once by shader_prewarm.tscn so the Forward+ shader cache holds the
// pipeline variants before the first gameplay frame is shown.

uniform vec3 tint : source_color = vec3(0.5, 0.5, 0.5);

void fragment() {
	ALBEDO = tint;
	ALPHA = 0.5;
}
