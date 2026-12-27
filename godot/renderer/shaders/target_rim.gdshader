shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_disabled, skip_vertex_transform, alpha_to_coverage;

// Open Tactical Lab — analytic sphere-impostor target material (shared by every target).
//
// Each target is ONE camera-facing quad (QuadMesh 1x1, scaled by 2r) that ray-traces ONE
// perfect sphere per pixel in world space: radius r, centre = model origin. A single
// smooth, glossy-matte ball - no second head orb, no surface pattern, no texture. The
// sphere is mathematically round with an anti-aliased silhouette at any distance and FOV:
// a continuous signed-distance coverage ramp (never a hit/miss sentinel, which broke
// fwidth() next to the edge) resolved per MSAA sample by alpha_to_coverage.
//
// The surface normal drives a clean PBR ball (lit albedo, tight roughness, soft fill):
//   rim       = pow(1 - clamp(dot(NORMAL, VIEW), 0, 1), rim_power)
//   flash     0..1 additive white-hot emissive pulse (decays in OTLTargetVisual)
//   ghost     0 = solid, 1 = alpha 0.35 with stronger emission (target only heard, not seen)
//   outline   crisp band hugging the silhouette: where NdotV < outline_width, colour *
//             outline_strength added on top (instance outline_strength 0 = off)
//   ping      0..1 expanding ring on the ball surface: ring centre travels across NdotV
//             from 1 - ping_x.
//
// Headshots are the upper cap of this same ball (sim: engine.rs HEAD_ZONE_FRAC), so the
// drawn ball and the hit volume are identical spheres.
//
// All per-target values are `instance uniform`s, so the whole target pool shares ONE
// ShaderMaterial and OTLTargetVisual drives its slot with set_instance_shader_parameter().

const float BOUND_RADIUS = 1.04;   // silhouette + anti-aliasing margin
const float RING_WIDTH = 0.075;
const float BALL_ROUGHNESS = 0.28;
const float BALL_SPECULAR = 0.6;
// Clearcoat flake lacquer: a sharp second specular lobe (built-in clearcoat) plus sparse
// micro-flake glints that flash as the view/sun half-vector sweeps across tilted flake
// normals on the sphere. Flake cells fade out once they shrink below ~1 px so glints
// never shimmer at long range.
const float BALL_CLEARCOAT = 0.85;
const float BALL_CLEARCOAT_ROUGHNESS = 0.07;
const float FLAKE_FREQ = 55.0;      // flake cells per metre (~1.8 cm)
const float FLAKE_TILT = 0.55;      // flake normal jitter
const float FLAKE_STRENGTH = 2.4;
const vec3 KEY_SUN_DIR = vec3(0.45, 0.62, 0.35); // matches OTLLightingRig.SUN_DIR

instance uniform vec3 body_color : source_color = vec3(0.15, 0.17, 0.21);
instance uniform vec3 rim_color : source_color = vec3(1.0, 0.69, 0.125);
instance uniform float rim_power = 2.5;
instance uniform float rim_strength = 2.2;
instance uniform float flash = 0.0;
instance uniform float ghost = 0.0;
instance uniform vec3 outline_color : source_color = vec3(0.22, 0.83, 0.95);
instance uniform float outline_width = 0.30;
instance uniform float outline_strength = 0.0;
instance uniform float ping_x = -2.0;   // 1 - 2 * ping; |ping_x| >= 1 => ring off

varying vec3 billboard_view;

float hash13(vec3 p3) {
	p3 = fract(p3 * 0.1031);
	p3 += dot(p3, p3.zyx + 31.32);
	return fract((p3.x + p3.y) * p3.z);
}

vec3 hash33(vec3 p3) {
	p3 = fract(p3 * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yxz + 33.33);
	return fract((p3.xxy + p3.yxx) * p3.zyx);
}

void vertex() {
	// World-space centre and radius come from the model matrix (MeshInstance scale = 2r).
	vec3 center_w = MODEL_MATRIX[3].xyz;
	float radius = length(MODEL_MATRIX[0].xyz) * 0.5;
	vec3 center_v = (VIEW_MATRIX * vec4(center_w, 1.0)).xyz;
	float r_out = radius * BOUND_RADIUS;
	float depth = max(-center_v.z, r_out * 1.05);
	float s_off = length(center_v.xy);   // radial offset of the centre from the view axis
	float dist = length(vec2(s_off, depth));
	float root = sqrt(max(dist * dist - r_out * r_out, 0.000001));
	// Exact half-extents of the silhouette cone cut by the image-parallel plane through the
	// centre. Off-axis the cone meets that plane obliquely: the outward side reaches further
	// than the inward side (at 26 deg, ~0.415 r vs ~0.336 r), so a plain on-axis
	// dist / sqrt(dist^2 - r^2) inflate clips the outward edge of balls near the screen
	// edge. half_rad covers the wider outward side; half_tan is the perpendicular extent.
	float half_rad = r_out * (depth * root + s_off * r_out) / max(depth * depth - r_out * r_out, 0.0001);
	float half_tan = r_out * root / sqrt(max(depth * depth + s_off * s_off - r_out * r_out, 0.0001));
	half_rad = min(half_rad, r_out * 10.0);
	half_tan = min(half_tan, r_out * 10.0);
	vec2 radial = s_off > 0.00001 ? center_v.xy / s_off : vec2(1.0, 0.0);
	vec2 tangent = vec2(-radial.y, radial.x);
	// QuadMesh vertices are +/-0.5, so * 2 gives the full half-extent per axis.
	vec2 corner = radial * (VERTEX.x * 2.0 * half_rad) + tangent * (VERTEX.y * 2.0 * half_tan);
	vec3 pos_v = vec3(center_v.xy + corner, center_v.z);
	VERTEX = pos_v;
	billboard_view = pos_v;
}

void fragment() {
	// Ray through this billboard point, in world space.
	vec3 ro = INV_VIEW_MATRIX[3].xyz;
	vec3 rw = (INV_VIEW_MATRIX * vec4(billboard_view, 1.0)).xyz;
	vec3 rd = normalize(rw - ro);

	vec3 center_w = MODEL_MATRIX[3].xyz;
	float radius = length(MODEL_MATRIX[0].xyz) * 0.5;

	// Ray / sphere in continuous form. `edge` is the signed distance (world units at the
	// sphere's depth) from the ray to the silhouette: positive inside, negative outside.
	// It stays finite in the miss pixels beside the edge (no hit-distance sentinel), so
	// fwidth(edge) is the real world size of one pixel in every pixel of the 2x2 quad and
	// the coverage ramp is exact. (A hit-or-miss distance made fwidth() explode next to
	// the edge and collapsed the ramp to a hard pixel-stair cutout.)
	vec3 oc = ro - center_w;
	float b = dot(oc, rd);
	float oc2 = dot(oc, oc);
	float h = b * b - (oc2 - radius * radius);
	float d_line = sqrt(max(oc2 - b * b, 0.0));
	float edge = radius - d_line;
	float px = max(fwidth(edge), 1e-6);
	float coverage = clamp(edge / px + 0.5, 0.0, 1.0);
	if (coverage <= 0.0) {
		discard;
	}

	// True hit point: nearest positive root of the same quadratic.
	float s_h = sqrt(max(h, 0.0));
	float t_hit = -b - s_h;
	if (t_hit < 0.0) {
		t_hit = -b + s_h;
	}

	// True visible surface point and its outward normal -> perfectly smooth shading.
	vec3 hit_pos = ro + rd * t_hit;
	vec3 n_w = normalize(hit_pos - center_w);
	NORMAL = normalize((VIEW_MATRIX * vec4(n_w, 0.0)).xyz);

	float ndv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float rim = pow(1.0 - ndv, rim_power);
	float g = step(0.5, ghost);

	// Clearcoat flake sparkle: sparse tilted micro-flakes over the sphere glint when their
	// normal lines up with the sun/view half-vector.
	vec3 flake_glint = vec3(0.0);
	float foot_w = length(fwidth(hit_pos));
	float flake_px = 1.0 / max(foot_w * FLAKE_FREQ, 1e-5);
	float flake_fade = smoothstep(1.15, 2.2, flake_px);
	if (flake_fade > 0.001) {
		vec3 fcell = floor(hit_pos * FLAKE_FREQ);
		vec3 frnd = hash33(fcell);
		vec3 fn = normalize(n_w + (frnd - 0.5) * (2.0 * FLAKE_TILT));
		vec3 hvec = normalize(normalize(KEY_SUN_DIR) - rd);
		float glint = pow(max(dot(fn, hvec), 0.0), 42.0);
		float gate = step(0.42, hash13(fcell + 17.0));
		flake_glint = mix(rim_color, vec3(1.0, 0.97, 0.92), 0.55) * glint * gate * FLAKE_STRENGTH * flake_fade;
	}

	// --- emission: rim glow, ghost fill, hit flash, acquire ping, outline band ---
	vec3 emission = rim_color * rim * rim_strength * (1.0 + g * 0.85);
	emission += rim_color * g * 0.22;
	// Self-lit fill keeps the shadow side the same saturated axis colour as the lit side.
	emission += body_color * 0.20;
	emission += vec3(1.0, 0.95, 0.86) * flash * (1.15 + rim * 1.6);

	// Highlight / acquire ping: a bright ring expanding over the visible ball surface.
	float px_abs = abs(ping_x);
	if (px_abs < 1.0) {
		float ring = 1.0 - smoothstep(0.0, RING_WIDTH, abs(ndv - px_abs));
		float fade = 1.0 - px_abs * px_abs;
		emission += mix(rim_color, vec3(1.0, 0.96, 0.86), 0.45) * ring * fade * 2.4;
	}

	// High-contrast outline: crisp band hugging the silhouette edge; the rim and fill are
	// dimmed inside the band so the outline colour stays readable. Gated on outline_strength
	// so an "off" preset leaves no tint on grazing faces.
	float band = (1.0 - smoothstep(outline_width * 0.86, outline_width, ndv)) * step(0.001, outline_strength);
	float outline = band * (1.0 - g * 0.5);
	emission *= 1.0 - outline * 0.80;
	emission += outline_color * outline_strength * outline;
	emission += vec3(1.0, 1.0, 1.0) * outline_strength * 0.25 * flash * outline;
	// Flake sparkle stays out of the outline band and dims on ghost targets.
	emission += flake_glint * (1.0 - outline * 0.8) * (1.0 - g * 0.65);

	// Smooth ball: soft shading gradient across the form (brighter centre, deeper edge),
	// clean specular highlight from the scene lights, matte-glossy roughness, plus a
	// lacquer clearcoat on top so the highlight splits into a soft lobe + crisp glint.
	float form = mix(0.80, 1.06, smoothstep(0.0, 0.85, ndv));
	ALBEDO = mix(body_color * form, outline_color * 0.45, clamp(outline * 0.7, 0.0, 1.0));
	ROUGHNESS = BALL_ROUGHNESS;
	METALLIC = 0.0;
	SPECULAR = BALL_SPECULAR;
	CLEARCOAT = BALL_CLEARCOAT * (1.0 - g * 0.6);
	CLEARCOAT_ROUGHNESS = BALL_CLEARCOAT_ROUGHNESS;
	EMISSION = emission;
	ALPHA = mix(1.0, 0.35, g) * coverage;
}
