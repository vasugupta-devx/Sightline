class_name OTLUiUtils
extends RefCounted
## Small factory + formatting helpers shared by the UI views and widgets.
## Everything returns plain Control nodes styled from the OTL tokens.

const Tokens = preload("res://ui/theme/tokens.gd")
const ThemeBuilder = preload("res://ui/theme/theme_builder.gd")
const VectorIcon = preload("res://ui/widgets/vector_icon.gd")
const TactileButton = preload("res://ui/components/tactile_button.gd")


## [param color] left null uses the active theme's primary text colour (OTLTokens.TEXT).
static func label(text: String, size: int = 14, color: Variant = null, bold: bool = false) -> Label:
	var col: Color = Tokens.TEXT if color == null else color as Color
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", Tokens.font(size, bold))
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## Section title with a short accent bar on the left (card headings across the shell).
static func card_title(text: String) -> HBoxContainer:
	var h: HBoxContainer = hbox(10)
	h.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var bar := ColorRect.new()
	bar.color = Tokens.ACCENT
	bar.custom_minimum_size = Vector2(4.0, 16.0)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(bar)
	h.add_child(label(text, Tokens.TYPE_LG, Tokens.TEXT, true))
	return h


## Tactile action button (OTLTactileButton): primary = filled accent call-to-action
## with a hover glow, otherwise a glass secondary button. Hover lifts, press squashes.
static func button(text: String, primary: bool = false) -> Button:
	var b: Button = TactileButton.new()
	b.text = text
	b.set("variant", TactileButton.VARIANT_PRIMARY if primary else TactileButton.VARIANT_SECONDARY)
	return b


## Transparent tertiary button (used by the nav rail, cancel / retry actions).
static func ghost_button(text: String) -> Button:
	var b: Button = TactileButton.new()
	b.text = text
	b.set("variant", TactileButton.VARIANT_GHOST)
	return b


static func hbox(sep: int = 8) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", sep)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return h


static func vbox(sep: int = 8) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", sep)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return v


## Invisible flexible spacer. Expands horizontally; keeps its natural (zero) height.
static func spacer() -> Control:
	var s := Control.new()
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return s


## Frosted glass card: translucent SURFACE_1, hairline light border, soft wide shadow and
## 18 px padding. [param surface] / [param border] override the glass fill / edge.
static func card(surface: Variant = null, border: Variant = null) -> PanelContainer:
	var p := PanelContainer.new()
	var sb: StyleBoxFlat = ThemeBuilder.card_style(surface, Tokens.RADIUS_LG, border)
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p


## Small pill label. [param accent] switches to the amber flagship tint.
static func chip(text: String, accent: bool = false) -> PanelContainer:
	var p := PanelContainer.new()
	var bg: Color = Tokens.with_alpha(Tokens.ACCENT, 0.18) if accent else Tokens.SURFACE_2
	var border: Color = Tokens.with_alpha(Tokens.ACCENT, 0.55) if accent else Tokens.BORDER
	var sb: StyleBoxFlat = ThemeBuilder.panel_style(bg, Tokens.RADIUS_SM, border, false)
	sb.content_margin_left = 8.0
	sb.content_margin_right = 8.0
	sb.content_margin_top = 2.0
	sb.content_margin_bottom = 2.0
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var l: Label = label(text, Tokens.TYPE_XS, Tokens.ACCENT if accent else Tokens.TEXT_MUTED, accent)
	p.add_child(l)
	return p


## Card containing a caption and a monospaced value; use ["root"] and ["value"].
static func stat_tile(caption: String) -> Dictionary:
	var p: PanelContainer = card()
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.custom_minimum_size = Vector2(120, 0)
	var v: VBoxContainer = vbox(4)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var cap: Label = label(caption, Tokens.TYPE_XS, Tokens.TEXT_MUTED, false)
	cap.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(cap)
	var value: Label = label("—", Tokens.TYPE_LG, Tokens.TEXT, true)
	value.add_theme_font_override("font", Tokens.mono(Tokens.TYPE_LG))
	value.clip_text = true
	v.add_child(value)
	p.add_child(v)
	return {"root": p, "value": value}


## Tinted inline banner with a vector icon (offline notices, retry hints).
## [param tint] left null uses the active theme's warning colour (OTLTokens.WARN).
static func banner(text: String, tint: Variant = null, icon_kind: String = "warning") -> PanelContainer:
	var t: Color = Tokens.WARN if tint == null else tint as Color
	var p := PanelContainer.new()
	var sb: StyleBoxFlat = ThemeBuilder.panel_style(Tokens.with_alpha(t, 0.12), Tokens.RADIUS_MD, Tokens.with_alpha(t, 0.55), false)
	sb.content_margin_left = 12.0
	sb.content_margin_right = 12.0
	sb.content_margin_top = 10.0
	sb.content_margin_bottom = 10.0
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var h: HBoxContainer = hbox(10)
	h.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var ic := VectorIcon.new()
	ic.kind = icon_kind
	ic.color = t
	ic.size_px = 18.0
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(ic)
	var l: Label = label(text, Tokens.TYPE_SM, Tokens.TEXT, false)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(l)
	p.add_child(h)
	return p


## Percentage string with a fixed number of decimals, e.g. 62.5 -> "62.5%".
static func fmt_pct(x: float, digits: int = 1) -> String:
	if is_nan(x) or is_inf(x):
		return "—"
	var d: int = maxi(0, digits)
	return "%s%%" % String.num(x, d)


## Fixed-decimal number, e.g. (46.694, 1) -> "46.7".
static func fmt_num(x: float, digits: int = 0) -> String:
	if is_nan(x) or is_inf(x):
		return "—"
	var d: int = maxi(0, digits)
	return String.num(x, d)


## Parse a user-typed float; returns [param fallback] when the text is not numeric.
static func parse_float(text: String, fallback: float = 0.0) -> float:
	var s: String = text.strip_edges()
	if s.is_empty() or not s.is_valid_float():
		return fallback
	return s.to_float()


## mm:ss clock. [param ceil_seconds] rounds up so a countdown shows 0:01 until it ends.
static func fmt_clock(ms: float, ceil_seconds: bool = false) -> String:
	var safe_ms: float = maxf(0.0, ms)
	var total_s: int = int(ceil(safe_ms / 1000.0)) if ceil_seconds else int(floor(safe_ms / 1000.0))
	var minutes: int = total_s / 60
	var seconds: int = total_s % 60
	return "%02d:%02d" % [minutes, seconds]


## JSON string / Dictionary -> Dictionary (empty Dictionary on any failure).
static func parse_dict(raw: Variant) -> Dictionary:
	if typeof(raw) == TYPE_DICTIONARY:
		return raw as Dictionary
	if typeof(raw) == TYPE_STRING:
		var parsed: Variant = JSON.parse_string(raw as String)
		if typeof(parsed) == TYPE_DICTIONARY:
			return parsed as Dictionary
	return {}


## Detach and free every child (used when rebuilding dynamic lists).
static func clear_children(node: Node) -> void:
	if node == null:
		return
	for child in node.get_children():
		node.remove_child(child)
		child.queue_free()


## Fetch an autoload child (input_cal / runner / telemetry) without assuming it is non-null.
static func bridge(svc: Node, property_name: String) -> Node:
	if svc == null:
		return null
	var raw: Variant = svc.get(property_name)
	if raw == null or not (raw is Node):
		return null
	return raw as Node
