shader_type spatial;
render_mode cull_back;

// Open Tactical Lab — world-space PBR surface: generated albedo tile + procedural structure.
//
// Each material carries one seamless albedo texture (Z-Image Turbo, 1024^2, normalised to
// mean 0.5) sampled through a world-space planar projection, so organic detail (pores,
// aggregate, brush grain, wear, smudges) survives at every scale and mip level. The shader
// keeps the architecture aligned to the real world grid: form-work seams, tie holes, panel
// seams, rivets, floor plates, grid lines, bevel grooves and corner screws are procedural.
//
// pattern 0: poured concrete  — texture (pores, stains, aggregate) + broad fbm tone clouds,
//                               wall water streaks, form-work seams, tie holes
// pattern 1: brushed metal    — texture (brush grain, scratches, patina) + rolling bands,
//                               procedural long scratches, panel seams with bevels, rivets
// pattern 2: matte grid       — texture (powder coat, wear, dust) + per-plate tone, traffic
//                               wear patches, anti-aliased grid + heavier major grid, lips
// pattern 3: dark trim panel  — texture (anodised grain, smudges) + groove, bevel, corner screws
//
// The texture luminance doubles as a height field: its signed deviation from 0.5 drives both
// the micro-normal (tangent-free screen-space derivative normal) and the roughness breakup.
// High-frequency procedural detail fades with the pixel footprint so distant walls never
// shimmer. Where tex_strength is 0 (no texture assigned) the shader degrades gracefully to
// low-frequency procedural tone only.
//
// Grid cell size = 1.0 / grid_scale metres (grid_scale 1.0 => 1 m cells, 0.5 => 2 m cells,
// 2.0 => 0.5 m cells). Line colour / strength are shared by pattern 2 (lines) and pattern 3
// (groove) and, faintly, by pattern 0 (seams) and pattern 1 (seams).

uniform int pattern : hint_range(0, 3) = 0;
uniform vec3 base_color : source_color = vec3(0.42, 0.44, 0.47);
uniform float roughness : hint_range(0.0, 1.0) = 0.85;
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform float grid_scale : hint_range(0.05, 16.0) = 1.0;
uniform vec3 line_color : source_color = vec3(0.07, 0.08, 0.10);
uniform float line_strength : hint_range(0.0, 1.0) = 0.6;
// Generated albedo tile, repeated every `tex_tile_m` metres in world space.
uniform sampler2D surface_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable, hint_default_white;
uniform float tex_tile_m : hint_range(0.25, 16.0) = 2.0;
uniform float tex_strength : hint_range(0.0, 1.5) = 0.0;
uniform float tex_relief : hint_range(0.0, 3.0) = 1.0;
uniform float tex_rough : hint_range(0.0, 1.0) = 0.5;
// Parallax occlusion mapping: marches the view ray through the tile's luminance height
// field in the planar projection, so pores, aggregate and wear shift with the view angle
// instead of lying flat on the wall. pom_depth = relief height in metres at full relief,
// pom_contrast widens the tile's narrow luminance spread into a 0..1 height field,
// pom_layers = march steps (1 or pom_strength 0 disables the march).
uniform float pom_strength : hint_range(0.0, 1.0) = 1.0;
uniform float pom_depth : hint_range(0.0, 0.12) = 0.024;
uniform float pom_contrast : hint_range(1.0, 24.0) = 4.0;
uniform int pom_layers : hint_range(1, 16) = 6;
// Clearcoat flake lacquer (metallic panels / trim): a sharp second specular lobe plus
// sparse tilted micro-flake glints. clearcoat 0 / flake_strength 0 disables them.
uniform float clearcoat : hint_range(0.0, 1.0) = 0.0;
uniform float flake_strength : hint_range(0.0, 2.0) = 0.0;

const vec3 KEY_SUN_DIR = vec3(0.45, 0.62, 0.35); // matches OTLLightingRig.SUN_DIR
const float FLAKE_FREQ = 46.0;   // flake cells per metre (~2.2 cm)
const float FLAKE_TILT = 0.36;   // flake normal jitter

varying vec3 world_pos;
varying vec3 world_normal;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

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

// Quintic value noise (C2 smooth, no directional lattice artifacts).
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float a = hash12(i);
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// 3-octave fbm with rotated octaves (0..1).
float fbm3(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80));
	for (int i = 0; i < 3; i++) {
		v += a * vnoise(p);
		p = rot * p * 2.11 + vec2(5.7, 9.4);
		a *= 0.5;
	}
	return v / 0.875;
}

float fbm2(vec2 p) {
	return vnoise(p) * 0.62 + vnoise(p * 2.13 + vec2(17.3, 5.1)) * 0.38;
}

// Anti-aliased world-space grid line mask, returns 0..1 (1 = on a line).
float grid_mask(vec2 uv, float cell, float width_px) {
	vec2 g = uv / max(cell, 0.001);
	vec2 d = abs(fract(g - 0.5) - 0.5) / max(fwidth(g), vec2(1e-5));
	float px = min(d.x, d.y);
	return 1.0 - smoothstep(0.0, max(width_px, 0.5), px);
}

// Analytic world-space distance (in metres) to the nearest cell border.
float cell_border_dist(vec2 uv, float cell) {
	vec2 g = uv / max(cell, 0.001);
	vec2 f = fract(g);
	vec2 e = min(f, 1.0 - f);
	return min(e.x, e.y) * max(cell, 0.001);
}

// Detail visibility for a feature of `freq` cycles per metre at pixel footprint `foot`
// metres (0 = too fine to resolve => fade out, 1 = fully visible).
float detail_fade(float freq, float foot) {
	return clamp(1.0 - foot * freq * 0.85, 0.0, 1.0);
}

// Round screw / rivet head centred on the nearest lattice point of `cell`. Returns
// vec3(face, rim_highlight, shadow) for a head of radius `rad_m` metres.
vec3 screw_head(vec2 uv, float cell, float rad_m) {
	vec2 g = uv / max(cell, 0.001);
	vec2 id = floor(g + 0.5);
	vec2 lp = (g - id) * cell;
	float r = length(lp);
	float face = 1.0 - smoothstep(rad_m * 0.72, rad_m, r);
	float rim = (1.0 - smoothstep(rad_m * 0.95, rad_m * 1.25, r)) * (1.0 - face);
	// Cross slot recessed into the head.
	float slot = (1.0 - smoothstep(0.0, rad_m * 0.12, abs(dot(lp, vec2(0.5, 0.866))))) * (1.0 - smoothstep(rad_m * 0.45, rad_m * 0.72, r));
	return vec3(face, rim, slot);
}

// Luminance (gamma-2 approximated) of one tile sample, used as the POM height field.
float tile_height(vec2 tuv, float lod, float contrast) {
	vec3 c = textureLod(surface_tex, tuv, lod).rgb;
	float lum = sqrt(max(dot(c, vec3(0.299, 0.587, 0.114)), 0.0));
	return clamp(0.5 + (lum - 0.46) * contrast, 0.0, 1.0);
}

// Parallax occlusion mapping in tile space. The view ray enters the relief slab at its
// top (y = 1) and marches toward the surface: at slab height y the visible tile uv is
// shifted by -view_uv / view_n * height_t * (1 - y). The first layer whose sampled height
// reaches the ray occludes it; the hit is refined by linear interpolation between the
// last two layers. textureLod with an explicit footprint LOD keeps the samples
// derivative-free inside the loop. Returns the shifted tile uv.
vec2 pom_tile_uv(vec2 tile_uv0, vec2 view_uv, float view_n, float height_t, float contrast, int layers, float lod) {
	float steps = float(max(layers, 1));
	float dy = 1.0 / steps;
	vec2 shift = (view_uv / view_n) * height_t;
	float y = 1.0;
	vec2 prev_uv = tile_uv0;
	float prev_y = 1.0;
	float prev_h = tile_height(tile_uv0, lod, contrast);
	vec2 cand = tile_uv0;
	float cand_h = prev_h;
	bool hit = false;
	for (int i = 0; i < 16; i++) {
		if (i >= layers) {
			break;
		}
		y -= dy;
		cand = tile_uv0 - shift * (1.0 - y);
		cand_h = tile_height(cand, lod, contrast);
		if (cand_h >= y) {
			hit = true;
			break;
		}
		prev_uv = cand;
		prev_y = y;
		prev_h = cand_h;
	}
	if (!hit) {
		return cand;
	}
	float d_prev = prev_y - prev_h;
	float d_hit = y - cand_h;
	float w = clamp(d_prev / max(d_prev - d_hit, 1e-4), 0.0, 1.0);
	return mix(prev_uv, cand, w);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 wn = normalize(world_normal);
	bool top_like = abs(wn.y) > 0.6;

	// Planar projection chosen from the world-space face normal so the pattern never
	// stretches on box sides (top/bottom faces use XZ, walls use the vertical plane).
	vec2 uv;
	if (top_like) {
		uv = world_pos.xz;
	} else if (abs(wn.x) > abs(wn.z)) {
		uv = vec2(world_pos.z, world_pos.y);
	} else {
		uv = vec2(world_pos.x, world_pos.y);
	}

	float cell = 1.0 / max(grid_scale, 0.001);
	float foot = max(fwidth(uv.x), fwidth(uv.y));
	vec3 line_c = line_color;
	float lstr = clamp(line_strength, 0.0, 1.0);

	// Generated albedo tile: tile-space uv, shifted by parallax occlusion mapping when
	// the surface carries a texture and the pixel footprint can still resolve the relief.
	vec2 tile_uv = uv / max(tex_tile_m, 0.05);
	float pom_fade = clamp(1.0 - foot * 130.0, 0.0, 1.0);
	if (pom_strength > 0.001 && pom_layers > 1 && pom_fade > 0.01 && tex_strength > 0.01) {
		vec3 vdir_w = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
		// View ray in the active planar projection's basis (tangent uv components, normal).
		vec2 v_uv = top_like ? vdir_w.xz : (abs(wn.x) > abs(wn.z) ? vdir_w.zy : vdir_w.xy);
		float v_n = max(abs(dot(vdir_w, wn)), 0.22);
		float pom_lod = max(log2(max(foot * 1024.0 / max(tex_tile_m, 0.05), 0.001)), 0.0);
		float height_t = (pom_depth * tex_relief * pom_strength * pom_fade) / max(tex_tile_m, 0.05);
		tile_uv = pom_tile_uv(tile_uv, v_uv, v_n, height_t, pom_contrast, pom_layers, pom_lod);
	}
	// One hardware-filtered sample with mip + anisotropy.
	vec3 tx = texture(surface_tex, tile_uv).rgb;
	// tv: signed luminance deviation from the tile mean (-1..1); also the height field.
	float tv = (dot(tx, vec3(0.299, 0.587, 0.114)) - 0.5) * 2.0 * tex_strength;
	// tx_d: tile colour around 1.0 so base_color keeps driving the palette.
	vec3 tx_d = mix(vec3(1.0), tx * 2.0, tex_strength);

	// Texture texels are ~2-4 mm: once a pixel covers several of them (about 3 m away for
	// a 2 m tile) the derivative normal and roughness breakup become sub-pixel noise, so
	// the tile's relief / roughness contribution fades out with the pixel footprint.
	float tex_fade = clamp(1.0 - foot * 200.0, 0.0, 1.0);
	float tex_tv = tv * tex_fade;

	vec3 albedo = base_color * tx_d;
	// Dark pores / dirt read as slightly rougher; bright worn edges catch more light.
	float rough = clamp(roughness - tex_rough * tex_tv * 0.30, 0.0, 1.0);
	float metal = metallic;
	float ao = 1.0;
	float height = tex_tv * 0.0026 * tex_relief;
	float bump = 2.0;

	if (pattern == 0) {
		// ---------------------------------------------------------------- poured concrete
		// Macro tone clouds + medium mottling on top of the tile (breaks visible repetition).
		float big = fbm3(uv * 0.27 + vec2(11.3, 4.1));
		float mid = vnoise(uv * 1.15 + vec2(3.3, 7.7));
		albedo *= 0.78 + 0.36 * big + 0.12 * (mid - 0.5);
		rough = clamp(rough + 0.08 * (mid - 0.5), 0.0, 1.0);
		height += (big - 0.5) * 0.0022 + (mid - 0.5) * 0.0010;

		// Vertical water streaks / efflorescence on walls (only where the wall projection is used).
		if (!top_like) {
			float col = fbm2(vec2(uv.x * 2.6, uv.y * 0.22) + vec2(5.1, 1.9));
			float gate = smoothstep(0.42, 0.70, vnoise(vec2(uv.x * 1.7, 2.3)));
			float streak = smoothstep(0.48, 0.72, col) * gate;
			albedo *= 1.0 - 0.20 * streak;
			albedo += vec3(0.035, 0.035, 0.030) * smoothstep(0.74, 0.88, col) * gate * 0.8;
			rough = clamp(rough + 0.10 * streak, 0.0, 1.0);
		}

		// Form-work seams: horizontal lifts every 1.2 m, vertical joints every 2.4 * cell.
		float row = uv.y / 1.2;
		float row_px = abs(fract(row - 0.5) - 0.5) / max(fwidth(row), 1e-5);
		float seam_h = 1.0 - smoothstep(0.0, 1.4, row_px);
		float colg = uv.x / (cell * 2.4);
		float col_px = abs(fract(colg - 0.5) - 0.5) / max(fwidth(colg), 1e-5);
		float seam_v = 1.0 - smoothstep(0.0, 1.1, col_px);
		float seam = clamp(seam_h * 0.85 + seam_v * 0.45, 0.0, 1.0) * lstr;
		// Chamfer highlight just beside the seam (lighter lip on the lit side).
		float lip_h = smoothstep(1.4, 2.2, row_px) * (1.0 - smoothstep(2.2, 4.6, row_px));
		float lip_v = smoothstep(1.1, 1.8, col_px) * (1.0 - smoothstep(1.8, 3.8, col_px));
		float lip = clamp(lip_h + lip_v * 0.6, 0.0, 1.0);
		albedo = mix(albedo, line_c, seam);
		albedo *= 1.0 + 0.11 * lip;
		ao *= 1.0 - 0.26 * seam;
		rough = clamp(rough + 0.14 * seam, 0.0, 1.0);

		// Tie holes: one per form panel centre, a dark recessed cone with a soft ring.
		vec2 panel = vec2(cell * 2.4, 1.2);
		vec2 ph = fract(uv / panel);
		vec2 tie_d = (ph - vec2(0.5, 0.5)) * panel;
		float tie_len = length(tie_d);
		float tie_vis = detail_fade(18.0, foot);
		float tie_hole = (1.0 - smoothstep(0.012, 0.020, tie_len)) * tie_vis;
		float tie_ring = (1.0 - smoothstep(0.020, 0.038, tie_len)) * (1.0 - smoothstep(0.012, 0.020, tie_len)) * tie_vis;
		albedo *= 1.0 - 0.50 * tie_hole;
		albedo *= 1.0 + 0.10 * tie_ring;
		ao *= 1.0 - 0.40 * tie_hole;

		float g_h = 1.0 - smoothstep(0.0, 0.03, min(fract(row), 1.0 - fract(row)) * 1.2);
		float g_v = 1.0 - smoothstep(0.0, 0.02, min(fract(colg), 1.0 - fract(colg)) * cell * 2.4);
		height -= max(g_h, g_v * 0.6) * 0.0028 + tie_hole * 0.006 + tie_ring * 0.0012;
		bump = 1.5;
	} else if (pattern == 1) {
		// ---------------------------------------------------------------- brushed metal
		// Rolling bands + subtle warm/cool patina drift (low frequency, hides tile repeat).
		float band = fbm2(vec2(uv.x * 0.55, uv.y * 2.1) + 4.0);
		albedo *= 0.90 + 0.20 * band;
		albedo *= mix(vec3(1.0, 0.985, 0.96), vec3(0.955, 0.98, 1.0), vnoise(uv * 0.21 + 12.0));
		rough = clamp(rough + 0.12 * (band - 0.5), 0.04, 1.0);
		height += (band - 0.5) * 0.0012;

		// Long horizontal scratches (thin, short, sparse).
		float scr_y = uv.y * 9.0 + 0.6 * vnoise(vec2(uv.x * 0.9, 3.0));
		float scr_line = abs(fract(scr_y) - 0.5) * 2.0;
		float scr_zone = step(0.86, hash12(vec2(floor(scr_y), 4.7)));
		float scr_x = step(0.72, vnoise(vec2(uv.x * 0.8, floor(scr_y) * 3.1)));
		float scratch = (1.0 - smoothstep(0.0, 0.035, scr_line)) * scr_zone * scr_x * detail_fade(9.0, foot);
		albedo = mix(albedo, albedo * 1.35 + 0.03, scratch * 0.6);
		rough = clamp(rough - 0.18 * scratch, 0.04, 1.0);

		// Panel seams (grooves with a bright chamfer lip on both sides) + heavy panel lines.
		float seam_cell = cell * 3.0;
		float seam = grid_mask(uv, seam_cell, 1.3) * lstr * 0.7;
		float major = grid_mask(uv, seam_cell * 4.0, 2.2) * lstr * 0.6;
		float sm = clamp(seam + major, 0.0, 1.0);
		float bdist = cell_border_dist(uv, seam_cell);
		float edge = 1.0 - smoothstep(0.0, 0.018, bdist);
		float lip = (1.0 - smoothstep(0.018, 0.052, bdist)) * (1.0 - edge);

		// Rivet heads at every panel corner.
		vec3 riv = screw_head(uv, seam_cell, 0.028);
		riv *= detail_fade(20.0, foot);

		albedo = mix(albedo, line_c, sm);
		albedo *= 1.0 + 0.16 * lip;
		albedo = mix(albedo, albedo * 1.30 + 0.04, riv.x * 0.85);
		albedo *= 1.0 - 0.45 * riv.z * riv.x;
		ao *= (1.0 - 0.22 * sm) * (1.0 - 0.30 * riv.x * (1.0 - riv.z));
		rough = clamp(rough + 0.12 * sm - 0.16 * riv.x, 0.0, 1.0);

		height -= edge * 0.005 - lip * 0.0016;
		height += riv.x * 0.0028 - riv.z * riv.x * 0.0018;
		bump = 1.8;
	} else if (pattern == 2) {
		// ---------------------------------------------------------------- matte grid (floor plates)
		vec2 pid = floor(uv / max(cell, 0.001));
		float plate = hash12(pid + 3.1);
		float plate2 = hash12(pid + 9.7);
		// Foot-traffic wear: lighter, smoother patches where the plates are polished.
		float wear = smoothstep(0.50, 0.74, fbm2(uv * 0.33 + vec2(21.0, 6.0)));
		albedo *= 0.94 + 0.12 * plate;
		albedo *= 1.0 + 0.10 * wear;
		albedo += vec3(0.030, 0.031, 0.033) * wear * smoothstep(0.80, 0.95, plate2);
		float lines = grid_mask(uv, cell, 1.25);
		float major = grid_mask(uv, cell * 4.0, 1.8);
		float mask = clamp(lines * 0.6 + major * 1.0, 0.0, 1.0) * lstr;
		albedo = mix(albedo, line_c, mask);
		// Embossed plate lip: a faint lighter fringe just outside every groove.
		float bd = cell_border_dist(uv, cell);
		float lip = (1.0 - smoothstep(0.012, 0.040, bd)) * detail_fade(25.0, foot);
		albedo *= 1.0 + 0.08 * lip;
		rough = clamp(rough + 0.05 * (plate - 0.5) - 0.12 * wear, 0.0, 1.0);
		ao *= 1.0 - 0.16 * mask;

		// Shallow grooves + low bump: grid reads as painted/printed lines with a little relief.
		float gap = 1.0 - smoothstep(0.0, 0.012, bd);
		float mgap = 1.0 - smoothstep(0.0, 0.02, cell_border_dist(uv, cell * 4.0));
		float in_groove = clamp(gap + mgap, 0.0, 1.0);
		float relief = detail_fade(45.0, foot);
		// Texture relief stays out of the grooves so sub-pixel seams never sparkle.
		height *= 1.0 - in_groove;
		height += (plate - 0.5) * 0.0010 * relief;
		height -= (gap * 0.0011 + mgap * 0.0014) * relief;
		height += lip * 0.0005 * relief;
		bump = 0.9;
	} else {
		// ---------------------------------------------------------------- dark trim panel
		float n2 = fbm2(uv * 1.6 + 8.0);
		vec2 g = uv / max(cell, 0.001);
		vec2 d = abs(fract(g - 0.5) - 0.5) / max(fwidth(g), vec2(1e-5));
		float border_px = min(d.x, d.y);
		float groove = 1.0 - smoothstep(1.2, 4.0, border_px);
		float bevel = 1.0 - smoothstep(3.0, 9.0, border_px);

		vec3 sr = screw_head(uv, cell, 0.016);
		sr *= detail_fade(24.0, foot);

		albedo *= 0.88 + 0.22 * n2;
		albedo *= 0.94 + 0.14 * bevel * (1.0 - groove) - 0.08 * groove;
		albedo = mix(albedo, line_c, groove * lstr);
		albedo = mix(albedo, albedo * 1.35 + 0.03, sr.x * 0.8);
		albedo *= 1.0 - 0.5 * sr.z * sr.x;
		rough = clamp(rough + 0.10 * (n2 - 0.5) - 0.14 * sr.x, 0.0, 1.0);
		metal = clamp(metallic + 0.35 * sr.x, 0.0, 1.0);
		ao *= (1.0 - 0.32 * groove) * (1.0 - 0.25 * sr.x * (1.0 - sr.z));

		float gdist = cell_border_dist(uv, cell);
		float ggroove = 1.0 - smoothstep(0.0, 0.02, gdist);
		float glip = 1.0 - smoothstep(0.02, 0.07, gdist);
		height += (n2 - 0.5) * 0.0016 - ggroove * 0.006 + glip * 0.0025;
		height += sr.x * 0.0022 - sr.z * sr.x * 0.0014;
		bump = 1.8;
	}

	// Grounded contact shading on vertical faces: darker + a touch grimy near the floor.
	if (!top_like) {
		float contact = smoothstep(-0.02, 0.60, world_pos.y);
		ao *= mix(0.52, 1.0, contact);
		albedo *= mix(0.80, 1.0, contact);
		rough = clamp(rough + 0.06 * (1.0 - contact), 0.0, 1.0);
	}

	// Clearcoat flake sparkle: sparse tilted micro-flakes embedded in the lacquer glint
	// when their normal lines up with the sun/view half-vector. Gated on the sun-facing
	// side (shadow-side flakes stay dark) and faded once flakes go sub-pixel.
	vec3 flake_glint = vec3(0.0);
	if (flake_strength > 0.001) {
		float flake_px = 1.0 / max(foot * FLAKE_FREQ, 1e-5);
		float flake_fade = smoothstep(1.15, 2.2, flake_px);
		if (flake_fade > 0.001) {
			vec3 fcell = floor(world_pos * FLAKE_FREQ);
			vec3 frnd = hash33(fcell);
			vec3 fn = normalize(wn + (frnd - 0.5) * (2.0 * FLAKE_TILT));
			vec3 to_eye_w = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
			vec3 sun_w = normalize(KEY_SUN_DIR);
			vec3 hvec = normalize(sun_w + to_eye_w);
			float glint = pow(max(dot(fn, hvec), 0.0), 64.0);
			float gate = step(0.62, hash13(fcell + 11.0));
			float sun_facing = clamp(dot(wn, sun_w) * 1.4 + 0.15, 0.0, 1.0);
			flake_glint = vec3(1.0, 0.96, 0.90) * glint * gate * sun_facing * flake_strength * flake_fade * 0.7;
		}
	}

	// Tangent-free micro-normal (screen-space derivatives of view-space position + height).
	vec3 bn = normalize(NORMAL);
	vec3 dpdx = dFdx(VERTEX);
	vec3 dpdy = dFdy(VERTEX);
	vec3 r1 = cross(dpdy, bn);
	vec3 r2 = cross(bn, dpdx);
	float det = dot(dpdx, r1);
	vec3 grad = (dFdx(height) * r1 + dFdy(height) * r2) / (abs(det) < 1e-12 ? 1e-12 : det);
	// Once a pixel footprint spans several centimetres the derivative of the procedural
	// height is sub-pixel noise (micro-normal shimmer), so fade the bump out with distance
	// and clamp its slope so a single bright sample can never flip the normal.
	float bump_fade = clamp(1.0 - foot * 28.0, 0.0, 1.0);
	float grad_len = length(grad);
	grad *= min(1.0, 0.075 / max(grad_len, 1e-6)) * bump_fade;
	NORMAL = normalize(bn - grad * bump);

	ALBEDO = albedo;
	ROUGHNESS = clamp(rough, 0.0, 1.0);
	METALLIC = clamp(metal, 0.0, 1.0);
	AO = clamp(ao, 0.0, 1.0);
	EMISSION = flake_glint;
	CLEARCOAT = clamp(clearcoat, 0.0, 1.0);
	CLEARCOAT_ROUGHNESS = 0.08;
}
