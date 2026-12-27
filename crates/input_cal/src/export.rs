//! Template expansion for the 1-click copy-paste config / console exporter.
//!
//! Templates live in `content/games.toml` (`[games.export] template = "..."`). Supported
//! placeholders: `{sens}`, `{ads_mult}`, `{dpi}`, `{yaw}`, `{fov}`. Unknown placeholders are left
//! verbatim so a typo in a user-edited database is visible instead of silently swallowed.

/// Values substituted into an export template.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ExportValues {
    pub sens: f64,
    pub ads_mult: f64,
    pub dpi: f64,
    pub yaw: f64,
    pub fov: f64,
}

/// Format a float with at most `decimals` fractional digits and no trailing zeros.
pub fn fmt_trim(v: f64, decimals: usize) -> String {
    if !v.is_finite() {
        return "0".to_string();
    }
    let s = format!("{v:.decimals$}");
    if s.contains('.') {
        let s = s.trim_end_matches('0').trim_end_matches('.');
        if s == "-0" || s.is_empty() {
            "0".to_string()
        } else {
            s.to_string()
        }
    } else {
        s
    }
}

/// Expand `template` with the given values.
pub fn render_template(template: &str, v: &ExportValues) -> String {
    template
        .replace("{sens}", &fmt_trim(v.sens, 4))
        .replace("{ads_mult}", &fmt_trim(v.ads_mult, 4))
        .replace("{dpi}", &fmt_trim(v.dpi, 2))
        .replace("{yaw}", &fmt_trim(v.yaw, 6))
        .replace("{fov}", &fmt_trim(v.fov, 2))
}

/// Names of every placeholder the exporter understands.
pub const PLACEHOLDERS: [&str; 5] = ["{sens}", "{ads_mult}", "{dpi}", "{yaw}", "{fov}"];

#[cfg(test)]
mod tests {
    use super::*;

    fn vals() -> ExportValues {
        ExportValues { sens: 2.14, ads_mult: 0.8, dpi: 800.0, yaw: 0.022, fov: 106.26 }
    }

    #[test]
    fn trims_trailing_zeros() {
        assert_eq!(fmt_trim(2.0, 4), "2");
        assert_eq!(fmt_trim(0.8000, 4), "0.8");
        assert_eq!(fmt_trim(2.1400, 4), "2.14");
        assert_eq!(fmt_trim(0.000022, 6), "0.000022");
        assert_eq!(fmt_trim(-0.0, 4), "0");
        assert_eq!(fmt_trim(106.26, 2), "106.26");
        assert_eq!(fmt_trim(f64::NAN, 2), "0");
    }

    #[test]
    fn expands_all_placeholders() {
        let t = "{sens}|{ads_mult}|{dpi}|{yaw}|{fov}";
        assert_eq!(render_template(t, &vals()), "2.14|0.8|800|0.022|106.26");
    }

    #[test]
    fn leaves_unknown_placeholders_verbatim() {
        let t = "a={sens} b={unknown} c={sens_y}";
        assert_eq!(render_template(t, &vals()), "a=2.14 b={unknown} c={sens_y}");
    }

    #[test]
    fn cs2_console_line() {
        let text = render_template(
            r#"sensitivity "{sens}"; zoom_sensitivity_ratio_mouse "{ads_mult}""#,
            &vals(),
        );
        assert_eq!(text, r#"sensitivity "2.14"; zoom_sensitivity_ratio_mouse "0.8""#);
    }

    #[test]
    fn multiline_template_is_preserved() {
        let text = render_template("a={sens}\nb={dpi}", &vals());
        assert_eq!(text, "a=2.14\nb=800");
    }
}
