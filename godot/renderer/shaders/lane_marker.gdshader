shader_type spatial;
render_mode cull_back;

// Open Tactical Lab — emissive lane / distance marker strip.
// EMISSION = color * energy * (0.65 + 0.35 * sin(TIME * pulse_speed + UV.x * 6.2831))
// pulse_speed 0 freezes the strip at 65 % brightness.

uniform vec3 color : source_color = vec3(1.0, 0.69, 0.125);
uniform float energy : hint_range(0.0, 16.0) = 2.5;
uniform float pulse_speed : hint_range(0.0, 20.0) = 2.0;

void fragment() {
	float pulse = 0.65 + 0.35 * sin(TIME * pulse_speed + UV.x * 6.2831);
	ALBEDO = color * 0.22;
	ROUGHNESS = 0.55;
	METALLIC = 0.0;
	EMISSION = color * energy * pulse;
}
