//! Field-of-view conversion and aspect-ratio stretch modes.
//!
//! All FOVs are in degrees. Horizontal and vertical FOV are related through the aspect ratio
//! `w / h`: `tan(hfov / 2) = aspect * tan(vfov / 2)`.

/// Which aspect ratio the game renders its horizontal FOV against.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AspectMode {
    /// Use the display's native aspect (no stretching).
    Native,
    /// 4:3 rendered image stretched to the display (classic "4:3 stretched").
    Stretched4x3,
    /// 16:10 render.
    Ratio16x10,
    /// 21:9 ultrawide render.
    Ultrawide21x9,
}

impl AspectMode {
    /// Parse the UI key (`"native"`, `"4:3_stretched"`, `"16:10"`, `"21:9"`).
    pub fn from_key(s: &str) -> Option<Self> {
        match s {
            "native" => Some(AspectMode::Native),
            "4:3_stretched" | "4:3" => Some(AspectMode::Stretched4x3),
            "16:10" => Some(AspectMode::Ratio16x10),
            "21:9" => Some(AspectMode::Ultrawide21x9),
            _ => None,
        }
    }

    /// Render aspect `(w, h)` used for FOV math, given the display's native aspect.
    pub fn render_aspect(self, native_aspect: f64) -> (f64, f64) {
        match self {
            AspectMode::Native => (native_aspect, 1.0),
            AspectMode::Stretched4x3 => (4.0, 3.0),
            AspectMode::Ratio16x10 => (16.0, 10.0),
            AspectMode::Ultrawide21x9 => (21.0, 9.0),
        }
    }
}

/// Vertical FOV for a horizontal FOV at aspect `w:h`.
pub fn vfov_from_hfov(hfov_deg: f64, aspect_w: f64, aspect_h: f64) -> f64 {
    if aspect_w <= 0.0 || aspect_h <= 0.0 {
        return f64::NAN;
    }
    let h = (hfov_deg.to_radians() * 0.5).tan();
    let v = h * aspect_h / aspect_w;
    2.0 * v.atan().to_degrees()
}

/// Horizontal FOV for a vertical FOV at aspect `w:h`.
pub fn hfov_from_vfov(vfov_deg: f64, aspect_w: f64, aspect_h: f64) -> f64 {
    if aspect_w <= 0.0 || aspect_h <= 0.0 {
        return f64::NAN;
    }
    let v = (vfov_deg.to_radians() * 0.5).tan();
    let h = v * aspect_w / aspect_h;
    2.0 * h.atan().to_degrees()
}

/// Horizontal stretch factor applied to the rendered image when `mode` is displayed on a screen
/// with `native_aspect` (e.g. 4:3 stretched on 16:9 → 1.333: targets are 33% wider).
pub fn horizontal_stretch(mode: AspectMode, native_aspect: f64) -> f64 {
    let (w, h) = mode.render_aspect(native_aspect);
    let rendered = w / h;
    if rendered >= native_aspect {
        1.0
    } else {
        native_aspect / rendered
    }
}

/// Horizontal FOV a game actually uses when its FOV setting is `hfov_at_16_9` and the player uses
/// `mode` on a display with `native_aspect`.
pub fn effective_hfov(hfov_native_deg: f64, mode: AspectMode, native_aspect: f64) -> f64 {
    let (nw, nh) = mode.render_aspect(native_aspect);
    let vfov = vfov_from_hfov(hfov_native_deg, native_aspect, 1.0);
    hfov_from_vfov(vfov, nw, nh)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trip_16_9() {
        for hfov in [80.0_f64, 90.0, 103.0, 110.0, 121.0] {
            let v = vfov_from_hfov(hfov, 16.0, 9.0);
            let back = hfov_from_vfov(v, 16.0, 9.0);
            assert!((back - hfov).abs() < 1e-9, "hfov {hfov} -> vfov {v} -> {back}");
        }
    }

    #[test]
    fn known_values() {
        // 90° horizontal at 4:3 is ≈ 73.74° vertical; 103° at 16:9 is ≈ 70.53° vertical.
        let v43 = vfov_from_hfov(90.0, 4.0, 3.0);
        assert!((v43 - 73.739_795).abs() < 1e-4, "{v43}");
        let v169 = vfov_from_hfov(103.0, 16.0, 9.0);
        assert!((v169 - 70.532_6).abs() < 1e-3, "{v169}");
    }

    #[test]
    fn four_by_three_stretched_on_16_9() {
        // Same vertical FOV (set by the 16:9 reference) → narrower horizontal FOV at 4:3.
        let eff = effective_hfov(103.0, AspectMode::Stretched4x3, 16.0 / 9.0);
        let v = vfov_from_hfov(103.0, 16.0, 9.0);
        let expected = hfov_from_vfov(v, 4.0, 3.0);
        assert!((eff - expected).abs() < 1e-9);
        assert!(eff < 103.0);
        assert!((horizontal_stretch(AspectMode::Stretched4x3, 16.0 / 9.0) - 4.0 / 3.0).abs() < 1e-9);
        assert!((horizontal_stretch(AspectMode::Native, 16.0 / 9.0) - 1.0).abs() < 1e-9);
        assert!((horizontal_stretch(AspectMode::Ultrawide21x9, 16.0 / 9.0) - 1.0).abs() < 1e-9);
    }
}
