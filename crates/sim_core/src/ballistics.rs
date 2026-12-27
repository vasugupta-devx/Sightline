//! Recoil curves, cone spread sampling and analytic ray-sphere hit tests.

use crate::rng::Rng;
use crate::weapons::{RecoilModel, RecoilSpec, SwaySpec, Weapon};

/// Build the deterministic recoil pattern (`max_shots` rows of `(pitch_deg, yaw_deg)` per shot).
///
/// The vertical kick ramps in over the first few rounds and then stays at `per_shot_pitch_deg`;
/// the horizontal kick alternates side with probability `yaw_frequency` per shot, with a
/// seed-driven magnitude in `0.45..1.0 × per_shot_yaw_deg`. When `yaw_frequency == 0` the
/// pattern drifts to the right only.
pub fn build_recoil_pattern(spec: &RecoilSpec) -> Vec<(f32, f32)> {
    let max_shots = spec.max_shots.max(1) as usize;
    let mut rng = Rng::new(spec.pattern_seed as u64);
    let mut out = Vec::with_capacity(max_shots);
    let mut sign = 1.0_f32;
    for i in 0..max_shots {
        let ramp = 0.6 + 0.4 * ((i as f32 + 1.0) / 3.0).min(1.0);
        let pitch = spec.per_shot_pitch_deg * ramp;
        let mag = spec.per_shot_yaw_deg * rng.range(0.45, 1.0);
        let yaw = mag * sign;
        if i > 0 {
            if rng.next_f32() < spec.yaw_frequency.clamp(0.0, 1.0) {
                sign = -sign;
            }
        } else if spec.yaw_frequency > 0.0 && rng.next_f32() < 0.5 {
            sign = -1.0;
        }
        out.push((pitch, yaw));
    }
    out
}

/// Build the recoil pattern for `weapon` (`(pitch_deg, yaw_deg)` rows, one per shot) according
/// to its `recoil_model`:
/// * `Legacy` — [`build_recoil_pattern`] over `weapon.recoil`;
/// * `FixedPattern` — the hand-authored `spray` rows (`[yaw_deg, pitch_deg]`) scaled by
///   `recoil_scale`; an empty spray falls back to the legacy curve;
/// * `SeededSway` — [`build_sway_pattern`] over `weapon.sway`, scaled by `recoil_scale`; a
///   missing sway falls back to the legacy curve.
pub fn build_weapon_pattern(weapon: &Weapon) -> Vec<(f32, f32)> {
    let scale = if weapon.recoil_scale.is_finite() { weapon.recoil_scale.max(0.0) } else { 1.0 };
    match weapon.recoil_model {
        RecoilModel::Legacy => build_recoil_pattern(&weapon.recoil),
        RecoilModel::FixedPattern => {
            if weapon.spray.is_empty() {
                build_recoil_pattern(&weapon.recoil)
            } else {
                weapon.spray.iter().map(|r| (r[1] * scale, r[0] * scale)).collect()
            }
        }
        RecoilModel::SeededSway => match &weapon.sway {
            Some(s) => build_sway_pattern(s, scale),
            None => build_recoil_pattern(&weapon.recoil),
        },
    }
}

/// Mode B — deterministic seeded sway pattern (`shots` rows of `(pitch_deg, yaw_deg)`).
///
/// The vertical kick climbs over the first `climb_shots` shots (weight `0.65 + 0.35 · progress`)
/// and then settles into `sustain_pitch × 0.85..1.15`. The horizontal kick starts in a seeded
/// direction, flips every `flip_after_shots + 0..=flip_jitter` shots, follows a diluted sine
/// oscillation (`|sin(τ · i · f + φ)|`, floor `0.35`) and ramps in over the first three shots
/// (`0.45 + 0.55 · min((i + 1) / 3, 1)`) so the opening of a spray stays tight. Identical seeds
/// give identical rows on every platform.
pub fn build_sway_pattern(spec: &SwaySpec, scale: f32) -> Vec<(f32, f32)> {
    let n = spec.shots.max(1) as usize;
    let mut rng = Rng::new(spec.seed as u64);
    let mut out = Vec::with_capacity(n);
    let climb_shots = spec.climb_shots.max(1);
    let base_flip = spec.flip_after_shots.max(1);
    let mut dir = if rng.next_f32() < 0.5 { -1.0_f32 } else { 1.0_f32 };
    let phase = rng.range(0.0, std::f32::consts::TAU);
    let mut next_flip = base_flip;
    for i in 0..n {
        let iu = i as u32;
        if iu >= next_flip {
            dir = -dir;
            let jitter = if spec.flip_jitter > 0 { rng.below(spec.flip_jitter + 1) } else { 0 };
            next_flip = iu + base_flip + jitter;
        }
        let pitch = if iu < climb_shots {
            spec.climb_pitch * (0.65 + 0.35 * ((iu + 1) as f32 / climb_shots as f32))
        } else {
            spec.sustain_pitch * rng.range(0.85, 1.15)
        };
        let ramp = 0.45 + 0.55 * ((i as f32 + 1.0) / 3.0).min(1.0);
        let osc = (std::f32::consts::TAU * i as f32 * spec.sway_frequency + phase).sin().abs().max(0.35);
        let yaw = spec.sway_yaw * ramp * osc * dir * rng.range(0.8, 1.0);
        out.push((pitch * scale, yaw * scale));
    }
    out
}

/// `recoil_curve(shot_index)`: the pattern row for a shot. Beyond `max_shots` the last row repeats,
/// with the yaw sign mirrored every `max_shots` shots so long sprays do not drift into a corner.
pub fn recoil_curve(pattern: &[(f32, f32)], shot_index: usize) -> (f32, f32) {
    if pattern.is_empty() {
        return (0.0, 0.0);
    }
    let n = pattern.len();
    if shot_index < n {
        pattern[shot_index]
    } else {
        let row = pattern[n - 1];
        let cycles = (shot_index - n + 1) as f32;
        let (p, y) = pattern[(shot_index - n) % n];
        let sign = if (cycles as usize / n).is_multiple_of(2) { 1.0 } else { -1.0 };
        (row.0 * 0.85 + p * 0.15, y * sign)
    }
}

/// Sample a direction inside a cone of half-angle `cone_deg` around the unit vector `forward`,
/// using the right-handed basis `(right, up)`, uniformly over the cone's solid angle.
pub fn sample_cone(forward: [f32; 3], right: [f32; 3], up: [f32; 3], cone_deg: f32, rng: &mut Rng) -> [f32; 3] {
    sample_cone_biased(forward, right, up, cone_deg, 0.0, rng)
}

/// Like [`sample_cone`] with a centre-bias exponent: `theta = cone · u^(0.5 + bias)` for a
/// uniform `u ∈ [0, 1)`. `bias = 0` is uniform over the cone area; `bias = 1` is linear in
/// angle; `bias = 2` strongly favours the centre (the exponent is clamped to `0..=2`).
pub fn sample_cone_biased(
    forward: [f32; 3],
    right: [f32; 3],
    up: [f32; 3],
    cone_deg: f32,
    center_bias: f32,
    rng: &mut Rng,
) -> [f32; 3] {
    if cone_deg <= 1e-6 {
        return normalize(forward);
    }
    let bias = if center_bias.is_finite() { center_bias.clamp(0.0, 2.0) } else { 0.0 };
    let theta = cone_deg.to_radians() * rng.next_f32().powf(0.5 + bias);
    let phi = rng.next_f32() * std::f32::consts::TAU;
    let (st, ct) = theta.sin_cos();
    let (sp, cp) = phi.sin_cos();
    let dir = [
        forward[0] * ct + (right[0] * cp + up[0] * sp) * st,
        forward[1] * ct + (right[1] * cp + up[1] * sp) * st,
        forward[2] * ct + (right[2] * cp + up[2] * sp) * st,
    ];
    normalize(dir)
}

/// Camera basis for a yaw/pitch pair in degrees. At `(0, 0)` the camera looks down `-Z` with
/// `+Y` up; positive yaw turns right, positive pitch looks up.
pub fn aim_basis(yaw_deg: f32, pitch_deg: f32) -> ([f32; 3], [f32; 3], [f32; 3]) {
    let (sy, cy) = yaw_deg.to_radians().sin_cos();
    let (sp, cp) = pitch_deg.to_radians().sin_cos();
    let forward = [sy * cp, sp, -cy * cp];
    let right = [cy, 0.0, sy];
    let up = [
        right[1] * forward[2] - right[2] * forward[1],
        right[2] * forward[0] - right[0] * forward[2],
        right[0] * forward[1] - right[1] * forward[0],
    ];
    (forward, right, up)
}

pub fn normalize(v: [f32; 3]) -> [f32; 3] {
    let len = (v[0] * v[0] + v[1] * v[1] + v[2] * v[2]).sqrt();
    if len > 1e-12 {
        [v[0] / len, v[1] / len, v[2] / len]
    } else {
        [0.0, 0.0, -1.0]
    }
}

pub fn dot(a: [f32; 3], b: [f32; 3]) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

pub fn sub(a: [f32; 3], b: [f32; 3]) -> [f32; 3] {
    [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
}

pub fn add(a: [f32; 3], b: [f32; 3]) -> [f32; 3] {
    [a[0] + b[0], a[1] + b[1], a[2] + b[2]]
}

pub fn scale(a: [f32; 3], s: f32) -> [f32; 3] {
    [a[0] * s, a[1] * s, a[2] * s]
}

pub fn dist(a: [f32; 3], b: [f32; 3]) -> f32 {
    let d = sub(a, b);
    (d[0] * d[0] + d[1] * d[1] + d[2] * d[2]).sqrt()
}

pub fn lerp3(a: [f32; 3], b: [f32; 3], t: f32) -> [f32; 3] {
    [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t]
}

/// Nearest positive ray-sphere intersection distance, or `None` when the ray misses.
/// `dir` must be normalised.
pub fn ray_sphere(origin: [f32; 3], dir: [f32; 3], center: [f32; 3], radius: f32) -> Option<f32> {
    if radius <= 0.0 {
        return None;
    }
    let oc = sub(origin, center);
    let b = dot(oc, dir);
    let c = dot(oc, oc) - radius * radius;
    let disc = b * b - c;
    if disc < 0.0 {
        return None;
    }
    let sq = disc.sqrt();
    let t0 = -b - sq;
    if t0 > 0.0 {
        return Some(t0);
    }
    let t1 = -b + sq;
    if t1 > 0.0 {
        // Origin is inside the sphere: count as an immediate hit.
        return Some(0.0);
    }
    None
}

/// Angle in degrees between the ray `(origin, dir)` and the direction to `point`.
pub fn angular_error_deg(origin: [f32; 3], dir: [f32; 3], point: [f32; 3]) -> f32 {
    let to = normalize(sub(point, origin));
    let c = dot(dir, to).clamp(-1.0, 1.0);
    c.acos().to_degrees()
}

/// Wrap an angle in degrees into `-180..=180`.
pub fn wrap_deg(mut a: f32) -> f32 {
    while a > 180.0 {
        a -= 360.0;
    }
    while a < -180.0 {
        a += 360.0;
    }
    a
}

#[cfg(test)]
mod tests {
    use super::*;

    fn spec() -> RecoilSpec {
        RecoilSpec {
            per_shot_pitch_deg: 0.9,
            per_shot_yaw_deg: 0.35,
            max_shots: 12,
            pattern_seed: 7,
            yaw_frequency: 0.55,
            reset_delay_s: 0.18,
            reset_speed: 14.0,
        }
    }

    #[test]
    fn recoil_pattern_is_deterministic_and_bounded() {
        let a = build_recoil_pattern(&spec());
        let b = build_recoil_pattern(&spec());
        assert_eq!(a, b);
        assert_eq!(a.len(), 12);
        for (p, y) in &a {
            assert!(*p > 0.0 && *p <= 0.9 + 1e-6);
            assert!(y.abs() <= 0.35 + 1e-6);
        }
        // The pattern actually alternates sides.
        let signs: Vec<f32> = a.iter().map(|(_, y)| y.signum()).collect();
        assert!(signs.windows(2).any(|w| w[0] != w[1]), "pattern never alternates: {signs:?}");
    }

    #[test]
    fn curve_repeats_and_mirrors_beyond_max() {
        let pat = build_recoil_pattern(&spec());
        assert_eq!(recoil_curve(&pat, 0), pat[0]);
        assert_eq!(recoil_curve(&pat, 11), pat[11]);
        let (p13, y13) = recoil_curve(&pat, 13);
        assert!(p13 > 0.0 && p13 < 1.0);
        assert!(y13.abs() <= 0.35 + 1e-6);
        // 12 shots later the yaw component mirrors.
        let (_, y25) = recoil_curve(&pat, 25);
        let (_, y13b) = recoil_curve(&pat, 13);
        assert!((y25 + y13b).abs() < 1e-6, "{y25} vs {y13b}");
        assert_eq!(recoil_curve(&[], 3), (0.0, 0.0));
    }

    #[test]
    fn basis_points_where_expected() {
        let (f, r, u) = aim_basis(0.0, 0.0);
        assert!((f[2] + 1.0).abs() < 1e-6 && f[1].abs() < 1e-6);
        assert!((r[0] - 1.0).abs() < 1e-6);
        assert!((u[1] - 1.0).abs() < 1e-6);
        let (f, _, _) = aim_basis(90.0, 0.0);
        assert!((f[0] - 1.0).abs() < 1e-6 && f[2].abs() < 1e-6, "{f:?}");
        let (f, _, _) = aim_basis(0.0, 90.0);
        assert!((f[1] - 1.0).abs() < 1e-6);
    }

    #[test]
    fn ray_sphere_hits_misses_and_inside() {
        let o = [0.0, 0.0, 0.0];
        let d = [0.0, 0.0, -1.0];
        let t = ray_sphere(o, d, [0.0, 0.0, -10.0], 0.5).unwrap();
        assert!((t - 9.5).abs() < 1e-5, "{t}");
        assert!(ray_sphere(o, d, [1.0, 0.0, -10.0], 0.5).is_none());
        assert!(ray_sphere(o, d, [0.0, 0.5, -10.0], 0.5).is_some()); // grazing
        assert_eq!(ray_sphere(o, d, [0.0, 0.0, 1.0], 0.5), None); // behind
        assert_eq!(ray_sphere(o, d, o, 0.5), Some(0.0)); // inside
        assert_eq!(ray_sphere(o, d, [0.0, 0.0, -10.0], 0.0), None);
    }

    #[test]
    fn cone_sampling_stays_inside_and_hits_centre_often_enough() {
        let (f, r, u) = aim_basis(0.0, 0.0);
        let mut rng = Rng::new(3);
        let mut inside = 0;
        for _ in 0..2000 {
            let d = sample_cone(f, r, u, 2.0, &mut rng);
            let ang = (-d[2]).clamp(-1.0, 1.0).acos().to_degrees();
            assert!(ang <= 2.0 + 1e-3, "{ang}");
            if ang <= 0.35 {
                inside += 1;
            }
        }
        // Area fraction (0.35/2)^2 ≈ 3 %.
        assert!(inside > 30 && inside < 110, "inside = {inside}");
        assert_eq!(sample_cone(f, r, u, 0.0, &mut rng), f);
    }

    fn sway() -> SwaySpec {
        SwaySpec {
            seed: 11,
            climb_pitch: 1.2,
            climb_shots: 4,
            sustain_pitch: 0.6,
            sway_yaw: 0.5,
            sway_frequency: 0.35,
            flip_after_shots: 5,
            flip_jitter: 1,
            shots: 24,
        }
    }

    #[test]
    fn sway_pattern_is_deterministic_and_bounded() {
        let a = build_sway_pattern(&sway(), 1.0);
        let b = build_sway_pattern(&sway(), 1.0);
        assert_eq!(a, b);
        assert_eq!(a.len(), 24);
        // Climb weights: 0.65 + 0.35 * (i / climb_shots).
        for (i, (p, y)) in a.iter().enumerate().take(4) {
            let want = 1.2 * (0.65 + 0.35 * (i as f32 + 1.0) / 4.0);
            assert!((p - want).abs() < 1e-5, "climb row {i}: {p} vs {want}");
            assert!(y.abs() <= 0.5 + 1e-5);
        }
        for (p, y) in a.iter().skip(4) {
            assert!(*p >= 0.6 * 0.85 - 1e-5 && *p <= 0.6 * 1.15 + 1e-5, "sustain {p}");
            assert!(y.abs() <= 0.5 + 1e-5, "yaw {y}");
        }
        // A different seed changes the pattern.
        let mut other = sway();
        other.seed = 12;
        assert_ne!(a, build_sway_pattern(&other, 1.0));
        // Scale applies to every row.
        let scaled = build_sway_pattern(&sway(), 2.0);
        for (r, s) in a.iter().zip(scaled.iter()) {
            assert!((r.0 * 2.0 - s.0).abs() < 1e-5 && (r.1 * 2.0 - s.1).abs() < 1e-5);
        }
    }

    #[test]
    fn biased_cone_pulls_samples_towards_the_centre() {
        let (f, r, u) = aim_basis(0.0, 0.0);
        let mean_angle = |bias: f32| {
            let mut rng = Rng::new(5);
            let mut sum = 0.0;
            for _ in 0..4000 {
                let d = sample_cone_biased(f, r, u, 4.0, bias, &mut rng);
                let ang = (-d[2]).clamp(-1.0, 1.0).acos().to_degrees();
                assert!(ang <= 4.0 + 1e-3, "{ang}");
                sum += ang;
            }
            sum / 4000.0
        };
        let (b0, b1, b2) = (mean_angle(0.0), mean_angle(1.0), mean_angle(2.0));
        assert!(b0 > b1 && b1 > b2, "centre bias must concentrate samples: {b0} {b1} {b2}");
        let mut rng = Rng::new(5);
        assert_eq!(sample_cone_biased(f, r, u, 0.0, 2.0, &mut rng), f);
    }

    #[test]
    fn angular_error_and_wrap() {
        let o = [0.0, 0.0, 0.0];
        let d = [0.0, 0.0, -1.0];
        assert!(angular_error_deg(o, d, [0.0, 0.0, -10.0]).abs() < 1e-4);
        let e = angular_error_deg(o, d, [1.0, 0.0, -10.0]);
        assert!((e - 1.0_f32.atan2(10.0).to_degrees()).abs() < 1e-4, "{e}");
        assert_eq!(wrap_deg(190.0), -170.0);
        assert_eq!(wrap_deg(-190.0), 170.0);
    }
}
