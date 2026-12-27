shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

// Open Tactical Lab — pooled additive VFX material (tracers, sparks, impact / headshot rings).
// One shared ShaderMaterial per shape family; every pooled instance drives its own look with
// instance uniforms, so the VFX pool never creates materials at runtime.
//   ring_shape 0: solid additive glow (tracer segments, spark streaks — fade via `fade`)
//   ring_shape 1: soft ring on a billboard quad (expanding ring flash; UV radial mask)
// `fade` 0..1 is the remaining life; the colour is `tint * fade * intensity`.

uniform float ring_shape : hint_range(0.0, 1.0) = 0.0;
instance uniform vec4 tint : source_color = vec4(1.0, 0.80, 0.42, 1.0);
instance uniform float fade = 1.0;
instance uniform float intensity = 2.2;

void fragment() {
	vec4 c = tint * intensity * fade;
	if (ring_shape > 0.5) {
		vec2 p = UV * 2.0 - 1.0;
		float r = length(p);
		float ring = smoothstep(0.55, 0.74, r) * (1.0 - smoothstep(0.86, 0.98, r));
		float inner = (1.0 - smoothstep(0.0, 0.55, r)) * 0.25;
		ALBEDO = c.rgb * (ring + inner);
	} else {
		ALBEDO = c.rgb;
	}
}
