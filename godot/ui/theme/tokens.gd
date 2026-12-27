class_name OTLTokens
extends RefCounted
## OTL matte-dark design tokens.
##
## Pure data + tiny helpers; no scene dependencies. Every UI script pulls colours,
## type sizes, spacing, radii and animation durations from here so the shell,
## views, HUD and widgets stay visually consistent.
##
## Typography: two bundled SIL OFL variable fonts (Inter for UI text, JetBrains Mono
## for numeric readouts) wrapped in cached [FontVariation]s. A [SystemFont] chain is
## used as fallback (missing glyphs, or if the bundled files are absent).

# --- Palette (theme-driven) -------------------------------------------------
# These are static vars rather than consts: switching the UI theme (set_theme) rewrites
# them in place and the shell rebuilds its surfaces with the new palette. Values are
# 8-digit RGBA hex so the translucent "glass" surfaces carry their own alpha.
static var BG := Color("0a0c10")            # app background (opaque base)
static var SURFACE_1 := Color("1b202c9e")   # glass cards, panels
static var SURFACE_2 := Color("242b3bbd")   # raised controls, hovered cards
static var SURFACE_3 := Color("2e374fd6")   # pressed controls, chips, tracks
static var BORDER := Color("ffffff1a")      # hairline glass edge
static var BORDER_STRONG := Color("ffffff38")  # hover / emphasised edges
static var TEXT := Color("eef1f6")          # primary text
static var TEXT_MUTED := Color("97a1b4")    # secondary text, captions
static var ACCENT := Color("ffb224")        # accent (primary actions, hits)
static var ACCENT_2 := Color("45d6f5")      # secondary data accent
static var GOOD := Color("45e0a0")
static var WARN := Color("ffb224")
static var BAD := Color("ff6273")
static var SHADOW := Color("0000005c")      # drop-shadow tint for glass surfaces

# --- In-drill HUD palette (fixed, independent of the UI theme) ---------------
# The HUD is drawn over the 3D arena, so it always keeps the dark matte palette with
# amber highlights - even when the menus use the light "daylight" theme.
const HUD_BG := Color("0a0c10")
const HUD_SURFACE_1 := Color("11141a")
const HUD_SURFACE_2 := Color("171b23")
const HUD_SURFACE_3 := Color("202634")
const HUD_BORDER := Color("2a3140")
const HUD_BORDER_STRONG := Color("3a4458")
const HUD_TEXT := Color("eef1f6")
const HUD_TEXT_MUTED := Color("97a1b4")
const HUD_ACCENT := Color("ffb224")
const HUD_ACCENT_2 := Color("45d6f5")
const HUD_GOOD := Color("45e0a0")
const HUD_WARN := Color("ffb224")
const HUD_BAD := Color("ff6273")

# --- UI themes ---------------------------------------------------------------
const THEME_DEFAULT := "midnight"
const THEME_ORDER: Array[String] = ["midnight", "aurora", "ocean", "ember", "forest", "daylight"]
const THEME_LABELS: Dictionary = {
	"midnight": "Midnight Amber",
	"aurora": "Aurora Violet",
	"ocean": "Deep Ocean",
	"ember": "Ember Dusk",
	"forest": "Forest Glass",
	"daylight": "Daylight Frost",
}
const THEME_HINTS: Dictionary = {
	"midnight": "Matte-black glass with the flagship amber accent.",
	"aurora": "Deep violet glass with violet + pink accents.",
	"ocean": "Navy glass with cyan + sea-green accents.",
	"ember": "Warm charcoal glass with coral + gold accents.",
	"forest": "Pine-black glass with emerald + sky accents.",
	"daylight": "Bright frosted-glass light theme with deep blue accents.",
}
const THEME_KEYS: Array[String] = ["bg", "surface_1", "surface_2", "surface_3", "border", "border_strong", "text", "text_muted", "accent", "accent_2", "good", "warn", "bad", "shadow", "glow_a", "glow_b"]

static var _themes: Dictionary = {
	"midnight": {
		"bg": Color("0a0c10"), "surface_1": Color("1b202c9e"), "surface_2": Color("242b3bbd"),
		"surface_3": Color("2e374fd6"), "border": Color("ffffff1a"), "border_strong": Color("ffffff38"),
		"text": Color("eef1f6"), "text_muted": Color("97a1b4"), "accent": Color("ffb224"),
		"accent_2": Color("45d6f5"), "good": Color("45e0a0"), "warn": Color("ffb224"),
		"bad": Color("ff6273"), "shadow": Color("0000005c"), "glow_a": Color("ffb224"), "glow_b": Color("45d6f5"),
	},
	"aurora": {
		"bg": Color("0c0a1a"), "surface_1": Color("1e1a3a9e"), "surface_2": Color("2a2452bd"),
		"surface_3": Color("383066d6"), "border": Color("ffffff1c"), "border_strong": Color("ffffff3d"),
		"text": Color("f3f0ff"), "text_muted": Color("a8a2cf"), "accent": Color("b993ff"),
		"accent_2": Color("ff8ad8"), "good": Color("5fe8b4"), "warn": Color("ffc46b"),
		"bad": Color("ff6b8c"), "shadow": Color("05030f66"), "glow_a": Color("b993ff"), "glow_b": Color("ff8ad8"),
	},
	"ocean": {
		"bg": Color("05101b"), "surface_1": Color("1023389e"), "surface_2": Color("17324dbd"),
		"surface_3": Color("1f4263d6"), "border": Color("ffffff1a"), "border_strong": Color("ffffff38"),
		"text": Color("eaf6ff"), "text_muted": Color("8db1cf"), "accent": Color("3fd2ff"),
		"accent_2": Color("62f0c6"), "good": Color("4fe5b2"), "warn": Color("ffc46b"),
		"bad": Color("ff6b80"), "shadow": Color("00081466"), "glow_a": Color("3fd2ff"), "glow_b": Color("62f0c6"),
	},
	"ember": {
		"bg": Color("140b0a"), "surface_1": Color("2c1a17a3"), "surface_2": Color("3d2420bf"),
		"surface_3": Color("52312bd6"), "border": Color("ffffff1c"), "border_strong": Color("ffffff3a"),
		"text": Color("fff2ea"), "text_muted": Color("d2ab9c"), "accent": Color("ff7d5c"),
		"accent_2": Color("ffcf5c"), "good": Color("6fe0a6"), "warn": Color("ffcf5c"),
		"bad": Color("ff5d73"), "shadow": Color("0a030266"), "glow_a": Color("ff6a45"), "glow_b": Color("ffcf5c"),
	},
	"forest": {
		"bg": Color("07130f"), "surface_1": Color("11271f9e"), "surface_2": Color("19382cbd"),
		"surface_3": Color("224b3bd6"), "border": Color("ffffff1a"), "border_strong": Color("ffffff38"),
		"text": Color("edfff6"), "text_muted": Color("94bdaa"), "accent": Color("47e3a2"),
		"accent_2": Color("7cd9ff"), "good": Color("7aebb0"), "warn": Color("ffd166"),
		"bad": Color("ff6b80"), "shadow": Color("000a0663"), "glow_a": Color("2fd08c"), "glow_b": Color("3fb9e8"),
	},
	"daylight": {
		"bg": Color("e8edf5"), "surface_1": Color("ffffffe6"), "surface_2": Color("d9e3f2dc"),
		"surface_3": Color("c9d5e8f0"), "border": Color("1a24382e"), "border_strong": Color("1a243859"),
		"text": Color("131a28"), "text_muted": Color("56627a"), "accent": Color("1c5fd6"),
		"accent_2": Color("0a86a6"), "good": Color("0e8a5e"), "warn": Color("b45309"),
		"bad": Color("c62f45"), "shadow": Color("101a3333"), "glow_a": Color("6f9cff"), "glow_b": Color("6fd8f0"),
	},
}

static var _theme_key: String = THEME_DEFAULT

## Global decorative-motion switch. The shell clears it while a drill is running so
## hover / press tweens never add frame-time jitter to the aim measurement.
static var motion_enabled: bool = true

# --- Type scale (px) -------------------------------------------------------
const TYPE_XS := 12
const TYPE_SM := 14
const TYPE_MD := 17
const TYPE_LG := 22
const TYPE_XL := 36

# --- Fonts -----------------------------------------------------------------
const FONT_SANS_PATH := "res://assets/fonts/InterVariable.ttf"
const FONT_MONO_PATH := "res://assets/fonts/JetBrainsMonoVariable.ttf"
const SANS_WEIGHT_REGULAR := 460.0
const SANS_WEIGHT_SEMIBOLD := 640.0
const SANS_WEIGHT_BOLD := 720.0
const MONO_WEIGHT := 520.0

const FONT_SANS_NAMES: Array[String] = [
	"Inter",
	"Segoe UI",
	"Helvetica Neue",
	"Roboto",
	"Arial",
	"DejaVu Sans",
	"Liberation Sans",
]

const FONT_MONO_NAMES: Array[String] = [
	"JetBrains Mono",
	"Cascadia Mono",
	"Consolas",
	"SF Mono",
	"Menlo",
	"DejaVu Sans Mono",
	"Liberation Mono",
	"Courier New",
]

# --- Spacing scale (px) ----------------------------------------------------
const SPACE_1 := 4
const SPACE_2 := 8
const SPACE_3 := 12
const SPACE_4 := 16
const SPACE_5 := 24
const SPACE_6 := 32

# --- Corner radii (px) -----------------------------------------------------
const RADIUS_SM := 6
const RADIUS_MD := 10
const RADIUS_LG := 14

# --- Motion (milliseconds) -------------------------------------------------
const DUR_FAST_MS := 120
const DUR_BASE_MS := 220

static var _font_cache: Dictionary = {}
static var _sans_base: Font = null
static var _mono_base: Font = null
static var _fallback_sans: Font = null
static var _fallback_mono: Font = null


## Normalised ease-out cubic: t in 0..1 -> 0..1.
static func ease_out_cubic(t: float) -> float:
	var x: float = clampf(t, 0.0, 1.0)
	var inv: float = 1.0 - x
	return 1.0 - inv * inv * inv


## Copy of [param c] with its alpha replaced by [param alpha].
static func with_alpha(c: Color, alpha: float) -> Color:
	return Color(c.r, c.g, c.b, clampf(alpha, 0.0, 1.0))


## Mix [param a] and [param b] (used for hover tints).
static func mix(a: Color, b: Color, weight: float = 0.5) -> Color:
	return a.lerp(b, clampf(weight, 0.0, 1.0))


# --- Theme switching -----------------------------------------------------------

## Currently active UI theme key (one of THEME_ORDER).
static func theme_key() -> String:
	return _theme_key


## Unknown keys fall back to THEME_DEFAULT ("midnight", the tuned matte look).
static func normalize_theme(key: String) -> String:
	var k: String = key.strip_edges().to_lower()
	return k if _themes.has(k) else THEME_DEFAULT


## Label for a theme key, e.g. "midnight" -> "Midnight Amber".
static func theme_label(key: String) -> String:
	return str(THEME_LABELS.get(normalize_theme(key), key))


## One-line description of a theme (shown under the theme toggles in Settings).
static func theme_hint(key: String) -> String:
	return str(THEME_HINTS.get(normalize_theme(key), ""))


## Switch the palette in place. Returns the normalised key that was applied.
## Widgets built or drawn after this call read the new colours from the static vars;
## the shell rebuilds its theme + views when the theme changes.
static func set_theme(key: String) -> String:
	var k: String = normalize_theme(key)
	_theme_key = k
	var p: Dictionary = _themes[k]
	BG = p["bg"]
	SURFACE_1 = p["surface_1"]
	SURFACE_2 = p["surface_2"]
	SURFACE_3 = p["surface_3"]
	BORDER = p["border"]
	BORDER_STRONG = p["border_strong"]
	TEXT = p["text"]
	TEXT_MUTED = p["text_muted"]
	ACCENT = p["accent"]
	ACCENT_2 = p["accent_2"]
	GOOD = p["good"]
	WARN = p["warn"]
	BAD = p["bad"]
	SHADOW = p["shadow"]
	return k


## Swatch colours of a theme for preview strips: [background, glass, accent, accent_2, text].
static func theme_swatch(key: String) -> Array[Color]:
	var p: Dictionary = _themes[normalize_theme(key)]
	var bg: Color = p["bg"]
	return [bg, p["surface_2"], p["accent"], p["accent_2"], p["text"]]


## Read `[ui] theme` from a settings file (never throws; missing/invalid -> default).
static func theme_from_config(cfg: ConfigFile) -> String:
	if cfg == null:
		return THEME_DEFAULT
	return normalize_theme(str(cfg.get_value("ui", "theme", THEME_DEFAULT)))


static func _system_font(names: Array[String], weight: int) -> SystemFont:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(names)
	f.font_weight = weight
	f.allow_system_fallback = true
	return f


static func _sans() -> Font:
	if _sans_base == null:
		var loaded: Resource = null
		if ResourceLoader.exists(FONT_SANS_PATH):
			loaded = load(FONT_SANS_PATH)
		if loaded is Font:
			_sans_base = loaded as Font
		else:
			_sans_base = _system_font(FONT_SANS_NAMES, 400)
	return _sans_base


static func _mono() -> Font:
	if _mono_base == null:
		var loaded: Resource = null
		if ResourceLoader.exists(FONT_MONO_PATH):
			loaded = load(FONT_MONO_PATH)
		if loaded is Font:
			_mono_base = loaded as Font
		else:
			_mono_base = _system_font(FONT_MONO_NAMES, 500)
	return _mono_base


static func _fallback(names: Array[String]) -> Font:
	if names == FONT_SANS_NAMES:
		if _fallback_sans == null:
			_fallback_sans = _system_font(FONT_SANS_NAMES, 400)
		return _fallback_sans
	if _fallback_mono == null:
		_fallback_mono = _system_font(FONT_MONO_NAMES, 500)
	return _fallback_mono


## Cached sans-serif [FontVariation] at [param size] px. [param weight] is the variable
## font's wght axis (see SANS_WEIGHT_*); [param bold] is kept as the simple boolean API.
static func font_variation(size: int, weight: float, tracking: float = 0.0) -> Font:
	var key: String = "sans:%d:%.0f:%.2f" % [size, weight, tracking]
	var cached: Variant = _font_cache.get(key)
	if cached != null and cached is Font:
		return cached as Font
	var fv := FontVariation.new()
	fv.base_font = _sans()
	# wght + optical size axes (Inter v4): larger headings get the tighter display cut.
	fv.variation_opentype = {
		TextServerManager.get_primary_interface().name_to_tag("wght"): weight,
		TextServerManager.get_primary_interface().name_to_tag("opsz"): clampf(float(size), 14.0, 32.0),
	}
	fv.spacing_glyph = tracking
	fv.fallbacks = [_fallback(FONT_SANS_NAMES)]
	_font_cache[key] = fv
	return fv


## Cached sans-serif font. Headings (>= 24 px) get a hair of negative tracking.
static func font(size: int, bold: bool = false) -> Font:
	var weight: float = SANS_WEIGHT_BOLD if bold else SANS_WEIGHT_REGULAR
	var tracking: float = -0.35 if (bold and size >= 24) else 0.0
	return font_variation(size, weight, tracking)


## Cached semibold sans font for compact UI labels (caps, table headers, chips).
static func semibold(size: int) -> Font:
	return font_variation(size, SANS_WEIGHT_SEMIBOLD, 0.0)


## Cached monospace font for numbers, codes and telemetry readouts.
static func mono(size: int, weight: float = MONO_WEIGHT) -> Font:
	var key: String = "mono:%d:%.0f" % [size, weight]
	var cached: Variant = _font_cache.get(key)
	if cached != null and cached is Font:
		return cached as Font
	var fv := FontVariation.new()
	fv.base_font = _mono()
	fv.variation_opentype = {
		TextServerManager.get_primary_interface().name_to_tag("wght"): weight,
	}
	fv.fallbacks = [_fallback(FONT_MONO_NAMES)]
	_font_cache[key] = fv
	return fv
