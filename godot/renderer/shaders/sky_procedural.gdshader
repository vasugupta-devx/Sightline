shader_type sky;

// Open Tactical Lab - procedural dusk sky.
// High-contrast zenith -> horizon gradient (deep cool zenith, brighter pale horizon band),
// warm glow on the sun side of the horizon, a faint star field at the zenith, a sun disc +
// halo, and two drifting cloud layers (mid fbm cumulus + high stretched cirrus) whose
// sun-facing side is lit by sampling the density again toward the sun.

uniform vec3 top_color : source_color = vec3(0.018, 0.032, 0.062);
uniform vec3 horizon_color : source_color = vec3(0.24, 0.31, 0.40);
uniform vec3 ground_color : source_color = vec3(0.022, 0.026, 0.034);
uniform vec3 sun_color : source_color = vec3(1.0, 0.84, 0.62);
uniform float sun_energy : hint_range(0.0, 32.0) = 5.0;
uniform vec3 sun_dir = vec3(0.45, 0.62, 0.35);
uniform float cloud_amount : hint_range(0.0, 1.0) = 0.42;
uniform float cloud_scale : hint_range(0.5, 16.0) = 2.4;
uniform float cloud_speed : hint_range(0.0, 2.0) = 0.012;
// Background extras (OTLWorldEnv backdrops): star brightness and a procedural horizon
// silhouette drawn into the sky itself (zero geometry, zero draw calls).
// scenery_style: 0 none, 1 mountains (two ranges), 2 city skyline, 3 rolling hills.
uniform float star_intensity : hint_range(0.0, 4.0) = 1.0;
uniform int scenery_style : hint_range(0, 3) = 0;
uniform vec3 scenery_color : source_color = vec3(0.035, 0.045, 0.065);
uniform vec3 scenery_far_color : source_color = vec3(0.085, 0.105, 0.145);
uniform float scenery_height : hint_range(0.0, 1.0) = 0.30;
uniform float scenery_lights : hint_range(0.0, 2.0) = 0.0;
// Crepuscular god rays: soft light streaks fanning out from the sun (0 = off). Driven per
// backdrop by OTLWorldEnv.BACKDROPS "rays"; purely analytic, no extra passes.
uniform float ray_strength : hint_range(0.0, 2.0) = 0.0;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float hash13(vec3 p3) {
	p3 = fract(p3 * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash12(i);
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm4(vec2 p) {
	float v = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 4; i++) {
		v += amp * value_noise(p);
		p = p * 2.07 + vec2(13.1, 7.7);
		amp *= 0.5;
	}
	return v;
}

float fbm5(vec2 p) {
	float v = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 5; i++) {
		v += amp * value_noise(p);
		p = p * 2.07 + vec2(13.1, 7.7);
		amp *= 0.5;
	}
	return v;
}

// Ridge profile on the unit azimuth circle (periodic => no seam behind the viewer).
float mountain_profile(vec2 dir, float seed) {
	float a = fbm4(dir * 1.9 + vec2(seed, 3.1));
	float r1 = 1.0 - abs(2.0 * a - 1.0);
	float b = fbm4(dir * 4.3 + vec2(11.0, seed));
	float r2 = 1.0 - abs(2.0 * b - 1.0);
	return clamp(0.16 + r1 * 0.55 + r2 * 0.29, 0.0, 1.0);
}

// City skyline: N periodic columns around the horizon, each with a hash-chosen tower height
// and a gap between towers. Returns height 0..1; id = building id, f = column fraction.
float skyline_profile(vec2 dir, out float id, out float f) {
	const float N = 48.0;
	float az = atan(dir.x, -dir.y);
	float u = (az / 6.2831853 + 0.5) * N;
	float ci = floor(u);
	f = fract(u);
	id = mod(ci, N);
	float h1 = hash12(vec2(id, 1.7));
	float h2 = hash12(vec2(id, 9.1));
	float h3 = hash12(vec2(id, 4.2));
	float present = step(0.24, h2);
	// Towers fill 55-100% of scenery_height so the skyline clears typical arena perimeter walls
	// (~15 deg at tac_site_a); a few gaps between buildings keep the roof line broken.
	float top = present * (0.55 + 0.45 * h1 * (0.6 + 0.4 * h3));
	float side = smoothstep(0.05, 0.09, f) * (1.0 - smoothstep(0.91, 0.95, f));
	return top * side;
}

void sky() {
	vec3 d = normalize(EYEDIR);
	vec3 s = normalize(sun_dir);
	float up = clamp(d.y, 0.0, 1.0);
	float sd = clamp(dot(d, s), 0.0, 1.0);

	// Vertical gradient with a brighter horizon band (tighter falloff => more contrast).
	vec3 col = mix(horizon_color, top_color, pow(up, 0.42));
	col += horizon_color * exp(-up * 7.5) * 0.22;

	// Warm afterglow on the horizon toward the sun's azimuth.
	vec2 hd = normalize(vec3(d.x, 0.0, d.z) + vec3(1e-5, 0.0, 0.0)).xz;
	vec2 hs = normalize(vec3(s.x, 0.0, s.z) + vec3(1e-5, 0.0, 0.0)).xz;
	float sun_az = clamp(dot(hd, hs), 0.0, 1.0);
	col += sun_color * pow(sun_az, 6.0) * exp(-up * 3.4) * 0.26;

	// Sparse, softly twinkling stars high in the sky.
	vec3 sp = d * 210.0;
	vec3 cell = floor(sp);
	vec3 f = fract(sp) - 0.5;
	float sh = hash13(cell);
	float star = step(0.9968, sh) * smoothstep(0.34, 0.0, length(f));
	float twinkle = 0.6 + 0.4 * sin(TIME * (1.2 + sh * 2.0) + sh * 31.0);
	col += vec3(0.80, 0.88, 1.0) * star * twinkle * smoothstep(0.06, 0.32, d.y) * star_intensity;

	// Clouds: a warped mid layer plus a stretched high cirrus sheet.
	float cloud_cover = 0.0;
	if (d.y > 0.005 && cloud_amount > 0.001) {
		vec2 cuv = d.xz / (d.y + 0.18) * cloud_scale;
		vec2 wind = vec2(TIME * cloud_speed, TIME * cloud_speed * 0.37);
		float w1 = fbm4(cuv * 0.55 + wind * 0.5 + vec2(3.1, 8.4));
		float w2 = fbm4(cuv * 0.55 + wind * 0.4 + vec2(11.7, 2.2));
		vec2 p = cuv + vec2(w1, w2) * 0.9 + wind;
		float c = fbm5(p);
		float detail = c * 0.72 + fbm4(p * 2.3 + vec2(5.2, 1.3) - wind * 0.6) * 0.28;
		float cover = smoothstep(0.80 - cloud_amount * 0.40, 0.97 - cloud_amount * 0.28, detail);
		cover *= smoothstep(0.0, 0.14, d.y);

		// Re-sample toward the sun to shade the cloud's sun-facing side.
		vec2 sun_dx = normalize(s.xz + vec2(1e-4, 0.0)) * 0.35;
		float lit = fbm4(p + sun_dx);
		float light_amt = clamp(0.5 + (lit - c) * 2.6, 0.0, 1.0);
		vec3 shadow_col = horizon_color * 0.62 + top_color * 0.25;
		vec3 lit_col = sun_color * 0.78 + horizon_color * 0.22;
		vec3 cloud_col = mix(shadow_col, lit_col, light_amt * (0.35 + 0.45 * sd + 0.15));
		col = mix(col, cloud_col, cover * 0.58);
		cloud_cover = cover;

		// High, wispy cirrus stretched along the x axis.
		vec2 p2 = cuv * vec2(0.55, 1.5) + wind * 1.7 + vec2(9.0, 2.0);
		float ci = fbm4(p2);
		float ci_cover = smoothstep(0.56, 0.86, ci) * smoothstep(0.02, 0.24, d.y) * 0.22;
		vec3 ci_col = mix(horizon_color, sun_color, 0.32 + 0.32 * sd);
		col = mix(col, ci_col, ci_cover * (1.0 - cover * 0.5));
	}

	// Fade the stars out under cloud cover (applied to the star term only).
	col -= vec3(0.80, 0.88, 1.0) * star * twinkle * smoothstep(0.06, 0.32, d.y) * cloud_cover * star_intensity;

	// Sun halo + hard disc (hidden below the horizon).
	float above = smoothstep(-0.02, 0.04, d.y);
	float halo = pow(sd, 10.0) * 0.28 + pow(sd, 90.0) * 0.55;
	float disc = smoothstep(0.99935, 0.99975, sd) * 3.2;
	col += sun_color * sun_energy * above * (halo + disc) * 0.35;

	// God rays: angular streak noise around the sun axis, drifting slowly, fading near the
	// disc and at the horizon, and softened where cloud cover sits between view and sun.
	if (ray_strength > 0.001 && sd > 0.30) {
		vec3 up_ref = abs(s.y) > 0.98 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
		vec3 su = normalize(cross(up_ref, s));
		vec3 sv = cross(s, su);
		vec2 rel = vec2(dot(d, su), dot(d, sv)) / max(sd, 0.08);
		float ang = atan(rel.y, rel.x);
		float drift = TIME * 0.025;
		float r1 = value_noise(vec2(ang * 2.6 + drift, 11.7));
		float r2 = value_noise(vec2(ang * 6.3 - drift * 0.7, 4.1));
		float r3 = value_noise(vec2(ang * 13.0 + drift * 0.4, 9.3));
		float streak = smoothstep(0.40, 0.78, r1 * 0.55 + r2 * 0.30 + r3 * 0.15);
		float fan = smoothstep(0.34, 0.62, sd) * (1.0 - smoothstep(0.972, 0.998, sd));
		float horizon = smoothstep(0.0, 0.10, d.y) * (1.0 - cloud_cover * 0.55);
		col += sun_color * streak * fan * horizon * ray_strength * (0.40 + 0.05 * sun_energy);
	}

	// Horizon scenery silhouette (procedural backdrop: mountains / skyline / hills).
	// Drawn after the sky glow but before the below-horizon ground bounce so the skylines
	// sit against the lit horizon and fade into the dark ground plane.
	if (scenery_style > 0 && d.y > -0.02) {
		vec2 dir2 = normalize(d.xz + vec2(1e-5, 1e-5));
		float aa = 0.0018;
		if (scenery_style == 1) {
			// Two mountain ranges: far (hazy, taller) behind near (darker).
			float h_far = scenery_height * (0.55 + 0.45 * mountain_profile(dir2, 3.7));
			float h_near = scenery_height * 0.62 * (0.30 + 0.70 * mountain_profile(dir2, 8.3));
			float m_far = 1.0 - smoothstep(h_far - aa, h_far + aa, d.y);
			float m_near = 1.0 - smoothstep(h_near - aa, h_near + aa, d.y);
			col = mix(col, mix(scenery_far_color, horizon_color, 0.18 * exp(-d.y * 6.0)), m_far * 0.90);
			// Snow / light tint near the near-range crests for depth.
			float crest = smoothstep(h_near * 0.55, h_near, d.y);
			vec3 near_col = mix(scenery_color, scenery_far_color, 0.30 * crest);
			col = mix(col, near_col, m_near * 0.95);
		} else if (scenery_style == 2) {
			float b_id = 0.0;
			float b_f = 0.0;
			float h_b = scenery_height * skyline_profile(dir2, b_id, b_f);
			float m = (1.0 - smoothstep(h_b - aa, h_b + aa, d.y)) * smoothstep(0.0, 0.002, h_b);
			float tone = hash12(vec2(b_id, 2.2));
			vec3 bcol = mix(scenery_far_color, scenery_color, 0.45 + 0.40 * tone);
			col = mix(col, bcol, m * 0.94);
			// Lit windows (only for backdrops with scenery_lights > 0, e.g. night).
			if (scenery_lights > 0.001) {
				// Window grid: rows normalised to the maximum tower height, 7 columns per tower.
				float rows = 96.0;
				float cols = 7.0;
				float wy = d.y / max(scenery_height, 0.001) * rows + tone * 2.0;
				float cx = floor(b_f * cols);
				float cy = floor(wy);
				vec2 wcell = vec2(cx + b_id * 13.0, cy + b_id * 57.0);
				float wu = fract(b_f * cols);
				float wv = fract(wy);
				float win = step(0.30, wu) * step(0.70, wu) * step(0.32, wv) * step(0.66, wv);
				float lit = step(0.50, hash12(wcell)) * win;
				col += vec3(1.0, 0.78, 0.45) * lit * m * scenery_lights;
			}
		} else {
			// Rolling hills: one soft layer.
			float h_h = scenery_height * (0.35 + 0.65 * fbm4(dir2 * 1.5 + vec2(5.0, 1.0)));
			float m = 1.0 - smoothstep(h_h - aa, h_h + aa, d.y);
			col = mix(col, scenery_color, m * 0.86);
		}
	}

	// Ground bounce below the horizon.
	col = mix(col, ground_color, smoothstep(0.0, -0.08, d.y));

	COLOR = col;
}
