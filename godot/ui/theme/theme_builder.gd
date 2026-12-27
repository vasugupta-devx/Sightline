class_name OTLTheme
extends RefCounted
## Builds the glassmorphic [Theme] used by the whole client (one per UI colour theme).
##
## Almost zero binary assets: surfaces are translucent [StyleBoxFlat]s with a hairline
## light edge and a soft drop shadow over the shell's ambient backdrop, fonts come from
## [OTLTokens] (bundled OFL variable fonts), and the few small icons the theme needs
## (slider grabbers, toggle switches) are generated in code as [ImageTexture]s.
## Apply the result once on the app shell root (`theme = OTLTheme.build()`); child
## controls inherit it. Rebuild after OTLTokens.set_theme() to switch the palette.

const Tokens = preload("res://ui/theme/tokens.gd")


## Rounded glass panel style. Used by cards, chips, banners and popups. [param border]
## left null uses the theme's hairline glass edge (OTLTokens.BORDER) at call time.
static func panel_style(surface: Color, radius: int = 10, border: Variant = null, shadow: bool = true) -> StyleBoxFlat:
	var edge: Color = Tokens.BORDER if border == null else border as Color
	var sb := StyleBoxFlat.new()
	sb.bg_color = surface
	sb.border_color = edge
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.corner_detail = 8
	sb.anti_aliasing = true
	if shadow and surface.a > 0.2:
		sb.shadow_color = Tokens.SHADOW
		sb.shadow_size = 10
		sb.shadow_offset = Vector2(0.0, 4.0)
	sb.content_margin_left = 12.0
	sb.content_margin_right = 12.0
	sb.content_margin_top = 12.0
	sb.content_margin_bottom = 12.0
	return sb


## Elevated frosted-glass card: translucent surface, hairline light border and a wide
## soft drop shadow (used by Ui.card() and the PanelContainer theme entry).
static func card_style(surface: Variant = null, radius: int = Tokens.RADIUS_LG, border: Variant = null) -> StyleBoxFlat:
	var fill: Color = Tokens.SURFACE_1 if surface == null else surface as Color
	var sb: StyleBoxFlat = panel_style(fill, radius, border, true)
	sb.shadow_color = Tokens.SHADOW
	sb.shadow_size = 24
	sb.shadow_offset = Vector2(0.0, 10.0)
	sb.corner_detail = 12
	sb.content_margin_left = 18.0
	sb.content_margin_right = 18.0
	sb.content_margin_top = 18.0
	sb.content_margin_bottom = 18.0
	return sb


## Subtle inner field/track style (glass tint, no shadow) for text inputs and tracks.
static func field_style(surface: Color, radius: int = 10, border: Variant = null) -> StyleBoxFlat:
	var edge: Color = Tokens.BORDER if border == null else border as Color
	var sb: StyleBoxFlat = panel_style(surface, radius, edge, false)
	return sb


static func _box(
	bg: Color,
	border: Color,
	radius: int,
	border_width: int = 1,
	margin_h: float = 12.0,
	margin_v: float = 8.0
) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_width)
	sb.set_corner_radius_all(radius)
	sb.corner_detail = 8
	sb.anti_aliasing = true
	sb.content_margin_left = margin_h
	sb.content_margin_right = margin_h
	sb.content_margin_top = margin_v
	sb.content_margin_bottom = margin_v
	return sb


static func _focus_box(ring: Color, radius: int, width: int = 2) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	sb.border_color = ring
	sb.set_border_width_all(width)
	sb.set_corner_radius_all(radius)
	sb.corner_detail = 8
	sb.anti_aliasing = true
	sb.expand_margin_left = 2.0
	sb.expand_margin_right = 2.0
	sb.expand_margin_top = 2.0
	sb.expand_margin_bottom = 2.0
	return sb


## Anti-aliased filled circle (optionally with an outer ring colour) as a tiny texture.
static func _disc_texture(size_px: int, fill: Color, ring: Color = Color(0, 0, 0, 0), ring_w: float = 0.0) -> ImageTexture:
	var img := Image.create(size_px, size_px, false, Image.FORMAT_RGBA8)
	var c: float = float(size_px) * 0.5
	var r: float = c - 1.5
	for y in size_px:
		for x in size_px:
			var d: float = Vector2(float(x) + 0.5 - c, float(y) + 0.5 - c).length()
			var a: float = clampf(r - d + 0.5, 0.0, 1.0)
			var col: Color = fill
			if ring_w > 0.0:
				var t: float = clampf(d - (r - ring_w) + 0.5, 0.0, 1.0)
				col = fill.lerp(ring, t)
			img.set_pixel(x, y, Color(col.r, col.g, col.b, a * col.a))
	return ImageTexture.create_from_image(img)


## Pill-shaped toggle switch icon (40x22) for CheckButton: track + knob.
static func _toggle_texture(on: bool, track: Color, knob: Color, ring: Color) -> ImageTexture:
	var w: int = 40
	var h: int = 22
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var rad: float = float(h) * 0.5
	for y in h:
		for x in w:
			var p := Vector2(float(x) + 0.5, float(y) + 0.5)
			# Signed distance to the pill (capsule) body.
			var cx: float = clampf(p.x, rad, float(w) - rad)
			var d: float = (p - Vector2(cx, rad)).length() - (rad - 1.0)
			var a: float = clampf(0.5 - d, 0.0, 1.0)
			var col: Color = track
			# 1.5 px ring on the pill edge.
			var edge: float = clampf(d + 1.5, 0.5, 1.0)
			col = col.lerp(ring, edge)
			# Knob.
			var kx: float = float(w) - rad if on else rad
			var kd: float = (p - Vector2(kx, rad)).length() - (rad - 5.5)
			var ka: float = clampf(0.5 - kd, 0.0, 1.0)
			col = col.lerp(knob, ka)
			img.set_pixel(x, y, Color(col.r, col.g, col.b, a))
	return ImageTexture.create_from_image(img)


static func _apply_button_font(t: Theme, type_name: String, normal: Color, hover: Color, pressed: Color, disabled: Color, focus: Color, weight: float = Tokens.SANS_WEIGHT_SEMIBOLD) -> void:
	t.set_font("font", type_name, Tokens.font_variation(Tokens.TYPE_SM, weight))
	t.set_font_size("font_size", type_name, Tokens.TYPE_SM)
	t.set_color("font_color", type_name, normal)
	t.set_color("font_hover_color", type_name, hover)
	t.set_color("font_pressed_color", type_name, pressed)
	t.set_color("font_hover_pressed_color", type_name, pressed)
	t.set_color("font_focus_color", type_name, focus)
	t.set_color("font_disabled_color", type_name, disabled)
	t.set_constant("h_separation", type_name, Tokens.SPACE_2)
	t.set_constant("outline_size", type_name, 0)


static func _apply_button_styles(t: Theme, type_name: String, normal: StyleBoxFlat, hover: StyleBoxFlat, pressed: StyleBoxFlat, focus: StyleBoxFlat, disabled: StyleBoxFlat) -> void:
	t.set_stylebox("normal", type_name, normal)
	t.set_stylebox("hover", type_name, hover)
	t.set_stylebox("pressed", type_name, pressed)
	t.set_stylebox("hover_pressed", type_name, pressed)
	t.set_stylebox("focus", type_name, focus)
	t.set_stylebox("disabled", type_name, disabled)


## Pill toggle chip used by OTLToggleGroup. Unselected = frosted glass pill; selected
## (button pressed) = accent-tinted glass with an accent ring and accent text.
static func _build_toggle_chip(t: Theme, type_name: String, radius: int, font_size: int, margin_h: float, margin_v: float, weight: float) -> void:
	t.set_type_variation(type_name, "Button")
	var normal: StyleBoxFlat = _box(Tokens.SURFACE_2, Tokens.BORDER, radius, 1, margin_h, margin_v)
	var hover: StyleBoxFlat = _box(Tokens.SURFACE_3, Tokens.BORDER_STRONG, radius, 1, margin_h, margin_v)
	var pressed: StyleBoxFlat = _box(Tokens.with_alpha(Tokens.ACCENT, 0.20), Tokens.ACCENT, radius, 1, margin_h, margin_v)
	var focus: StyleBoxFlat = _focus_box(Tokens.ACCENT_2, radius)
	var disabled: StyleBoxFlat = _box(Tokens.with_alpha(Tokens.SURFACE_1, 0.45), Tokens.BORDER, radius, 1, margin_h, margin_v)
	_apply_button_styles(t, type_name, normal, hover, pressed, focus, disabled)
	_apply_button_font(t, type_name, Tokens.TEXT_MUTED, Tokens.TEXT, Tokens.ACCENT, Tokens.TEXT_MUTED, Tokens.TEXT, weight)
	t.set_font("font", type_name, Tokens.font_variation(font_size, weight))
	t.set_font_size("font_size", type_name, font_size)
	t.set_constant("h_separation", type_name, 6)


static func _apply_tab_styles(t: Theme, type_name: String) -> void:
	var radius: int = Tokens.RADIUS_MD
	var tab_selected: StyleBoxFlat = _box(Tokens.SURFACE_2, Tokens.ACCENT, radius, 0, 18.0, 10.0)
	tab_selected.corner_radius_bottom_left = 0
	tab_selected.corner_radius_bottom_right = 0
	tab_selected.border_width_bottom = 2

	var tab_unselected: StyleBoxFlat = _box(Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.0), radius, 0, 18.0, 10.0)
	tab_unselected.corner_radius_bottom_left = 0
	tab_unselected.corner_radius_bottom_right = 0

	var tab_hovered: StyleBoxFlat = _box(Tokens.SURFACE_2, Tokens.BORDER, radius, 0, 18.0, 10.0)
	tab_hovered.corner_radius_bottom_left = 0
	tab_hovered.corner_radius_bottom_right = 0
	tab_hovered.border_width_bottom = 1

	var tab_disabled: StyleBoxFlat = _box(Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.0), radius, 0, 18.0, 10.0)
	tab_disabled.corner_radius_bottom_left = 0
	tab_disabled.corner_radius_bottom_right = 0

	var tab_focus: StyleBoxFlat = _focus_box(Tokens.ACCENT_2, radius)
	tab_focus.expand_margin_left = 1.0
	tab_focus.expand_margin_right = 1.0
	tab_focus.expand_margin_top = 1.0
	tab_focus.expand_margin_bottom = -1.0
	tab_focus.corner_radius_bottom_left = 0
	tab_focus.corner_radius_bottom_right = 0

	t.set_stylebox("tab_selected", type_name, tab_selected)
	t.set_stylebox("tab_unselected", type_name, tab_unselected)
	t.set_stylebox("tab_hovered", type_name, tab_hovered)
	t.set_stylebox("tab_disabled", type_name, tab_disabled)
	t.set_stylebox("tab_focus", type_name, tab_focus)

	t.set_font("font", type_name, Tokens.font_variation(Tokens.TYPE_SM, Tokens.SANS_WEIGHT_SEMIBOLD))
	t.set_font_size("font_size", type_name, Tokens.TYPE_SM)
	t.set_color("font_selected_color", type_name, Tokens.TEXT)
	t.set_color("font_unselected_color", type_name, Tokens.TEXT_MUTED)
	t.set_color("font_hovered_color", type_name, Tokens.TEXT)
	t.set_color("font_focus_color", type_name, Tokens.TEXT)
	t.set_color("font_disabled_color", type_name, Tokens.TEXT_MUTED)
	t.set_constant("h_separation", type_name, 6)
	t.set_constant("tab_separation", type_name, 6)
	t.set_constant("outline_size", type_name, 0)


static func _apply_scrollbar(t: Theme, type_name: String, vertical: bool) -> void:
	var track: StyleBoxFlat = _box(Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.0), 5, 0, 3.0, 3.0)
	var grabber: StyleBoxFlat = _box(Tokens.BORDER_STRONG, Color(0.0, 0.0, 0.0, 0.0), 5, 0, 3.0, 3.0)
	var grabber_hot: StyleBoxFlat = _box(Tokens.TEXT_MUTED, Color(0.0, 0.0, 0.0, 0.0), 5, 0, 3.0, 3.0)
	t.set_stylebox("scroll", type_name, track)
	t.set_stylebox("grabber", type_name, grabber)
	t.set_stylebox("grabber_highlight", type_name, grabber_hot)
	t.set_stylebox("grabber_pressed", type_name, grabber_hot)
	if vertical:
		t.set_constant("minimum_grab_thickness", type_name, 28)


## Build a fresh Theme. Cheap enough to call once per shell / standalone view.
static func build() -> Theme:
	var t := Theme.new()
	var r: int = Tokens.RADIUS_MD
	var base_font: Font = Tokens.font(Tokens.TYPE_SM, false)
	t.default_font = base_font
	t.default_font_size = Tokens.TYPE_SM

	# --- Label -------------------------------------------------------------
	t.set_font("font", "Label", base_font)
	t.set_font_size("font_size", "Label", Tokens.TYPE_SM)
	t.set_color("font_color", "Label", Tokens.TEXT)
	t.set_color("font_shadow_color", "Label", Color(0.0, 0.0, 0.0, 0.0))
	t.set_constant("line_spacing", "Label", 4)

	# --- Button ------------------------------------------------------------
	var btn_normal: StyleBoxFlat = _box(Tokens.SURFACE_2, Tokens.BORDER, r, 1, 18.0, 10.0)
	var btn_hover: StyleBoxFlat = _box(Tokens.SURFACE_3, Tokens.BORDER_STRONG, r, 1, 18.0, 10.0)
	var btn_pressed: StyleBoxFlat = _box(Tokens.mix(Tokens.SURFACE_3, Tokens.BG, 0.25), Tokens.ACCENT, r, 1, 18.0, 10.0)
	var btn_focus: StyleBoxFlat = _focus_box(Tokens.ACCENT_2, r)
	var btn_disabled: StyleBoxFlat = _box(Tokens.SURFACE_1, Tokens.BORDER, r, 1, 18.0, 10.0)
	_apply_button_styles(t, "Button", btn_normal, btn_hover, btn_pressed, btn_focus, btn_disabled)
	_apply_button_font(t, "Button", Tokens.TEXT, Tokens.TEXT, Tokens.TEXT, Tokens.TEXT_MUTED, Tokens.TEXT)

	# --- PrimaryButton (amber call-to-action) --------------------------------
	var pri_normal: StyleBoxFlat = _box(Tokens.ACCENT, Tokens.ACCENT, r, 1, 18.0, 10.0)
	var pri_hover: StyleBoxFlat = _box(Tokens.mix(Tokens.ACCENT, Tokens.TEXT, 0.22), Tokens.ACCENT, r, 1, 18.0, 10.0)
	var pri_pressed: StyleBoxFlat = _box(Tokens.mix(Tokens.ACCENT, Tokens.BG, 0.18), Tokens.ACCENT, r, 1, 18.0, 10.0)
	var pri_focus: StyleBoxFlat = _focus_box(Tokens.TEXT, r)
	var pri_disabled: StyleBoxFlat = _box(Tokens.mix(Tokens.SURFACE_3, Tokens.ACCENT, 0.25), Tokens.BORDER, r, 1, 18.0, 10.0)
	t.set_type_variation("PrimaryButton", "Button")
	_apply_button_styles(t, "PrimaryButton", pri_normal, pri_hover, pri_pressed, pri_focus, pri_disabled)
	_apply_button_font(t, "PrimaryButton", Tokens.BG, Tokens.BG, Tokens.BG, Tokens.TEXT_MUTED, Tokens.BG, Tokens.SANS_WEIGHT_BOLD)

	# --- GhostButton (transparent tertiary / nav) ----------------------------
	var ghost_normal: StyleBoxFlat = _box(Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.0), r, 1, 16.0, 10.0)
	var ghost_hover: StyleBoxFlat = _box(Tokens.SURFACE_2, Tokens.BORDER, r, 1, 16.0, 10.0)
	var ghost_pressed: StyleBoxFlat = _box(Tokens.SURFACE_3, Tokens.ACCENT, r, 1, 16.0, 10.0)
	var ghost_focus: StyleBoxFlat = _focus_box(Tokens.ACCENT_2, r)
	var ghost_disabled: StyleBoxFlat = _box(Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.0), r, 1, 16.0, 10.0)
	t.set_type_variation("GhostButton", "Button")
	_apply_button_styles(t, "GhostButton", ghost_normal, ghost_hover, ghost_pressed, ghost_focus, ghost_disabled)
	_apply_button_font(t, "GhostButton", Tokens.TEXT_MUTED, Tokens.TEXT, Tokens.TEXT, Tokens.with_alpha(Tokens.TEXT_MUTED, 0.5), Tokens.TEXT)

	# --- LineEdit ------------------------------------------------------------
	var field_bg: Color = Tokens.mix(Tokens.SURFACE_1, Tokens.BG, 0.30)
	var le_normal: StyleBoxFlat = _box(field_bg, Tokens.BORDER, r, 1, 12.0, 10.0)
	var le_focus: StyleBoxFlat = _box(field_bg, Tokens.ACCENT_2, r, 2, 11.0, 9.0)
	var le_readonly: StyleBoxFlat = _box(field_bg, Tokens.mix(Tokens.BORDER, Tokens.SURFACE_1, 0.4), r, 1, 12.0, 10.0)
	t.set_stylebox("normal", "LineEdit", le_normal)
	t.set_stylebox("focus", "LineEdit", le_focus)
	t.set_stylebox("read_only", "LineEdit", le_readonly)
	t.set_font("font", "LineEdit", base_font)
	t.set_font_size("font_size", "LineEdit", Tokens.TYPE_SM)
	t.set_color("font_color", "LineEdit", Tokens.TEXT)
	t.set_color("font_selected_color", "LineEdit", Tokens.TEXT)
	t.set_color("font_uneditable_color", "LineEdit", Tokens.TEXT_MUTED)
	t.set_color("font_placeholder_color", "LineEdit", Tokens.TEXT_MUTED)
	t.set_color("caret_color", "LineEdit", Tokens.ACCENT)
	t.set_color("selection_color", "LineEdit", Tokens.with_alpha(Tokens.ACCENT, 0.30))
	t.set_color("clear_button_color", "LineEdit", Tokens.TEXT_MUTED)
	t.set_color("clear_button_color_pressed", "LineEdit", Tokens.ACCENT)
	t.set_constant("minimum_character_width", "LineEdit", 4)
	t.set_constant("caret_width", "LineEdit", 2)

	# --- ItemList (weapon picker on the hub) ------------------------------------
	t.set_stylebox("panel", "ItemList", _box(field_bg, Tokens.BORDER, r, 1, 6.0, 6.0))
	t.set_stylebox("focus", "ItemList", StyleBoxEmpty.new())
	t.set_stylebox("cursor", "ItemList", _box(Tokens.mix(Tokens.SURFACE_3, Tokens.ACCENT, 0.30), Color(0.0, 0.0, 0.0, 0.0), Tokens.RADIUS_SM, 0, 8.0, 5.0))
	t.set_stylebox("cursor_unfocused", "ItemList", _box(Tokens.SURFACE_3, Color(0.0, 0.0, 0.0, 0.0), Tokens.RADIUS_SM, 0, 8.0, 5.0))
	t.set_font("font", "ItemList", base_font)
	t.set_font_size("font_size", "ItemList", Tokens.TYPE_SM)
	t.set_color("font_color", "ItemList", Tokens.TEXT)
	t.set_color("font_selected_color", "ItemList", Tokens.TEXT)
	t.set_color("font_hovered_color", "ItemList", Tokens.TEXT)
	t.set_color("font_hovered_selected_color", "ItemList", Tokens.TEXT)
	t.set_color("font_disabled_color", "ItemList", Tokens.TEXT_MUTED)
	t.set_constant("v_separation", "ItemList", 4)
	t.set_constant("h_separation", "ItemList", 8)
	t.set_constant("icon_margin", "ItemList", 6)
	t.set_constant("line_separation", "ItemList", 2)

	# --- OptionButton (inherits Button visuals, adds its own type name) -------
	var opt_normal: StyleBoxFlat = _box(Tokens.SURFACE_2, Tokens.BORDER, r, 1, 14.0, 9.0)
	var opt_hover: StyleBoxFlat = _box(Tokens.SURFACE_3, Tokens.BORDER_STRONG, r, 1, 14.0, 9.0)
	var opt_pressed: StyleBoxFlat = _box(Tokens.SURFACE_3, Tokens.ACCENT, r, 1, 14.0, 9.0)
	var opt_focus: StyleBoxFlat = _focus_box(Tokens.ACCENT_2, r)
	var opt_disabled: StyleBoxFlat = _box(Tokens.SURFACE_1, Tokens.BORDER, r, 1, 14.0, 9.0)
	_apply_button_styles(t, "OptionButton", opt_normal, opt_hover, opt_pressed, opt_focus, opt_disabled)
	_apply_button_font(t, "OptionButton", Tokens.TEXT, Tokens.TEXT, Tokens.TEXT, Tokens.TEXT_MUTED, Tokens.TEXT, Tokens.SANS_WEIGHT_REGULAR)
	t.set_constant("arrow_margin", "OptionButton", 12)
	t.set_constant("modulate_arrow", "OptionButton", 0)

	# --- PopupMenu (OptionButton dropdowns) -----------------------------------
	var pop_panel: StyleBoxFlat = panel_style(Tokens.SURFACE_2, r, Tokens.BORDER_STRONG)
	pop_panel.shadow_size = 14
	pop_panel.shadow_offset = Vector2(0.0, 5.0)
	pop_panel.shadow_color = Color(0.0, 0.0, 0.0, 0.45)
	t.set_stylebox("panel", "PopupMenu", pop_panel)
	t.set_stylebox("hover", "PopupMenu", _box(Tokens.SURFACE_3, Tokens.SURFACE_3, Tokens.RADIUS_SM, 0, 8.0, 6.0))
	t.set_stylebox("separator", "PopupMenu", _box(Tokens.BORDER, Tokens.BORDER, 0, 0, 0.0, 1.0))
	t.set_font("font", "PopupMenu", base_font)
	t.set_font_size("font_size", "PopupMenu", Tokens.TYPE_SM)
	t.set_color("font_color", "PopupMenu", Tokens.TEXT)
	t.set_color("font_hover_color", "PopupMenu", Tokens.TEXT)
	t.set_color("font_disabled_color", "PopupMenu", Tokens.TEXT_MUTED)
	t.set_color("font_separator_color", "PopupMenu", Tokens.TEXT_MUTED)
	t.set_constant("v_separation", "PopupMenu", 7)
	t.set_constant("item_start_padding", "PopupMenu", 12)
	t.set_constant("item_end_padding", "PopupMenu", 12)

	# --- Panels (frosted glass cards) -------------------------------------------
	t.set_stylebox("panel", "PanelContainer", card_style())
	t.set_stylebox("panel", "Panel", card_style())

	# --- TabContainer / TabBar -------------------------------------------------
	t.set_stylebox("panel", "TabContainer", card_style())
	t.set_stylebox("tabbar_background", "TabContainer", StyleBoxEmpty.new())
	t.set_constant("side_margin", "TabContainer", 0)
	_apply_tab_styles(t, "TabContainer")
	_apply_tab_styles(t, "TabBar")

	# --- HSlider ----------------------------------------------------------------
	var track: StyleBoxFlat = _box(Tokens.SURFACE_3, Color(0.0, 0.0, 0.0, 0.0), 3, 0, 0.0, 3.0)
	var fill: StyleBoxFlat = _box(Tokens.ACCENT, Color(0.0, 0.0, 0.0, 0.0), 3, 0, 0.0, 3.0)
	var fill_hot: StyleBoxFlat = _box(Tokens.mix(Tokens.ACCENT, Tokens.TEXT, 0.2), Color(0.0, 0.0, 0.0, 0.0), 3, 0, 0.0, 3.0)
	t.set_stylebox("slider", "HSlider", track)
	t.set_stylebox("grabber_area", "HSlider", fill)
	t.set_stylebox("grabber_area_highlight", "HSlider", fill_hot)
	t.set_icon("grabber", "HSlider", _disc_texture(22, Tokens.TEXT, Tokens.BG, 2.0))
	t.set_icon("grabber_highlight", "HSlider", _disc_texture(22, Tokens.ACCENT, Tokens.BG, 2.0))
	t.set_icon("grabber_disabled", "HSlider", _disc_texture(22, Tokens.TEXT_MUTED, Tokens.BG, 2.0))
	t.set_constant("center_grabber", "HSlider", 1)
	t.set_constant("grabber_offset", "HSlider", 0)

	# --- CheckButton (code-drawn pill switches) ---------------------------------
	var cb_empty: StyleBoxEmpty = StyleBoxEmpty.new()
	var cb_normal: StyleBoxFlat = _box(Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.0), r, 0, 8.0, 5.0)
	var cb_hover: StyleBoxFlat = _box(Tokens.SURFACE_2, Color(0.0, 0.0, 0.0, 0.0), r, 0, 8.0, 5.0)
	var cb_pressed: StyleBoxFlat = _box(Tokens.SURFACE_3, Color(0.0, 0.0, 0.0, 0.0), r, 0, 8.0, 5.0)
	t.set_stylebox("normal", "CheckButton", cb_normal)
	t.set_stylebox("hover", "CheckButton", cb_hover)
	t.set_stylebox("pressed", "CheckButton", cb_pressed)
	t.set_stylebox("hover_pressed", "CheckButton", cb_pressed)
	t.set_stylebox("focus", "CheckButton", _focus_box(Tokens.ACCENT_2, r))
	t.set_stylebox("disabled", "CheckButton", cb_empty)
	var knob_off: Color = Tokens.mix(Tokens.TEXT_MUTED, Tokens.TEXT, 0.35)
	t.set_icon("checked", "CheckButton", _toggle_texture(true, Tokens.ACCENT, Tokens.BG, Tokens.ACCENT))
	t.set_icon("unchecked", "CheckButton", _toggle_texture(false, Tokens.SURFACE_3, knob_off, Tokens.BORDER_STRONG))
	t.set_icon("checked_disabled", "CheckButton", _toggle_texture(true, Tokens.mix(Tokens.SURFACE_3, Tokens.ACCENT, 0.35), Tokens.BG, Tokens.BORDER))
	t.set_icon("unchecked_disabled", "CheckButton", _toggle_texture(false, Tokens.SURFACE_2, Tokens.BORDER_STRONG, Tokens.BORDER))
	t.set_font("font", "CheckButton", Tokens.font_variation(Tokens.TYPE_SM, Tokens.SANS_WEIGHT_SEMIBOLD))
	t.set_font_size("font_size", "CheckButton", Tokens.TYPE_SM)
	t.set_color("font_color", "CheckButton", Tokens.TEXT)
	t.set_color("font_hover_color", "CheckButton", Tokens.TEXT)
	t.set_color("font_pressed_color", "CheckButton", Tokens.TEXT)
	t.set_color("font_hover_pressed_color", "CheckButton", Tokens.TEXT)
	t.set_color("font_focus_color", "CheckButton", Tokens.TEXT)
	t.set_color("font_disabled_color", "CheckButton", Tokens.TEXT_MUTED)
	t.set_constant("h_separation", "CheckButton", 8)

	# --- ToggleChip (pill toggle used by OTLToggleGroup) --------------------------
	var chip_r: int = 18
	_build_toggle_chip(t, "ToggleChip", chip_r, Tokens.TYPE_SM, 14.0, 7.0, Tokens.SANS_WEIGHT_SEMIBOLD)
	_build_toggle_chip(t, "ToggleChipCompact", chip_r, Tokens.TYPE_XS, 11.0, 5.0, Tokens.SANS_WEIGHT_SEMIBOLD)

	# --- ScrollContainer + scrollbars --------------------------------------------
	t.set_stylebox("panel", "ScrollContainer", StyleBoxEmpty.new())
	_apply_scrollbar(t, "VScrollBar", true)
	_apply_scrollbar(t, "HScrollBar", false)

	# --- Tooltip -------------------------------------------------------------------
	t.set_stylebox("panel", "TooltipPanel", _box(Tokens.SURFACE_3, Tokens.BORDER_STRONG, Tokens.RADIUS_SM, 1, 10.0, 7.0))
	t.set_font("font", "TooltipLabel", base_font)
	t.set_font_size("font_size", "TooltipLabel", Tokens.TYPE_XS)
	t.set_color("font_color", "TooltipLabel", Tokens.TEXT)

	return t
