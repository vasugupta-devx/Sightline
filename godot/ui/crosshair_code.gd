class_name OTLCrosshairCode
extends RefCounted
## Share-code codec for crosshair settings.
##
## Two text formats are understood by [method decode] (plain text parsing only):
##
## [b]OTL1-…[/b] — this project's own share code, three dash-separated parts:
##   OTL1       format tag — version 1 of the Sightline crosshair codec
##   payload    URL-safe base64 (unpadded) of "length|gap|thickness|dot|colour|outline"
##   check      4 hex characters — first 4 of SHA-256(payload text)
##
## Payload text example: "6|3|2|1|ffb020|1" → length 6 px, gap 3 px, thickness 2 px,
## centre dot on, colour #FFB020, outline on. Values snap to the 0.5 px slider grid;
## length/gap are clamped to 0–20 px, thickness to 1–8 px. Decoding never trusts the
## payload alone: the check suffix must match, all six fields must parse and every
## value must sit inside those ranges.
##
## [b]Profile codes (0;…)[/b] — the popular semicolon-separated "0;s;1;P;c;5;…" text
## people share from a well-known tactical shooter's crosshair profile screen. The
## numeric version tag ("0") is followed by key;value pairs; capital P, A and S open
## the primary, aim-down-sights and sniper sections. Only the primary reticle is
## mapped onto this app's crosshair (inner arm length, gap, thickness, centre dot,
## colour and outline); features this app does not draw — outer lines, line/outline
## opacity, error growth, vertical-only lengths, ADS and sniper reticles — are listed
## in the returned "skipped" array so the UI can say exactly what was left out.
## Nothing is read from, or written to, any game or process.

const PREFIX := "OTL1-"
const SEP := "-"
const FIELD_SEP := "|"
const FIELD_COUNT := 6
const CHECK_CHARS := 4
const MAX_INPUT_CHARS := 256
const LIMIT_LENGTH := Vector2(0.0, 20.0)
const LIMIT_GAP := Vector2(0.0, 20.0)
const LIMIT_THICKNESS := Vector2(1.0, 8.0)
const DEFAULT_HEX := "ffb020"

const FORMAT_OTL1 := "otl1"
const FORMAT_VALORANT := "valorant"
const PROFILE_VERSION := "0"
const PROFILE_SEP := ";"
## Colour presets 0–7 of profile codes (8 = custom hex in the "u" key).
const PROFILE_COLOR_PRESETS: Array[String] = ["ffffff", "00ff00", "7fff00", "dfff00", "ffff00", "00ffff", "ff00ff", "ff0000"]
## Single-letter keys that may follow a capital S inside a sniper section.
const PROFILE_SNIPER_KEYS: Array[String] = ["c", "u", "d", "z", "a", "s", "h", "t", "o"]


## Crosshair config → share code, e.g. "OTL1-M3wzfDItZmZiMDIwfDE-1A2B".
## Accepts the same dictionary as [method OTLSettingsView.crosshair_config].
static func encode(cfg: Dictionary) -> String:
	var n: Dictionary = _normalise(cfg)
	var payload: String = _payload_text(n)
	return "%s%s%s%s" % [PREFIX, _b64_encode(payload), SEP, _checksum(payload)]


## True when [param raw] looks like a semicolon-separated profile code: a bare "0"
## (the default profile) or a numeric version tag followed by ";…" fields.
static func is_profile_code(raw: String) -> bool:
	var code: String = _strip_whitespace(raw)
	if code == PROFILE_VERSION:
		return true
	var cut: int = code.find(PROFILE_SEP)
	if cut <= 0 or cut > 3:
		return false
	var tag: String = code.substr(0, cut)
	for i in tag.length():
		if tag[i] < "0" or tag[i] > "9":
			return false
	return true


## Share code or profile code → {ok: bool, cfg: Dictionary, error: String,
## format: "otl1" | "valorant", skipped: PackedStringArray}.
## On success cfg holds {length, gap, thickness, dot, color: Color, outline} and
## "skipped" names profile features this app has no setting for (empty for OTL1 codes).
static func decode(raw: String) -> Dictionary:
	var code: String = _strip_whitespace(raw)
	if code.is_empty():
		return _failure("Paste a crosshair code to import.")
	if code.length() > MAX_INPUT_CHARS:
		return _failure("That text is too long to be a crosshair code.")
	if not code.to_upper().begins_with(PREFIX):
		if is_profile_code(code):
			return _decode_profile(code)
		return _failure("That isn't a crosshair code — paste an OTL1-… share code or a profile code like 0;s;1;P;… .")
	var rest: String = code.substr(PREFIX.length())
	var cut: int = rest.rfind(SEP)
	if cut <= 0:
		return _failure("The code is incomplete — copy the whole OTL1-… string.")
	var body: String = rest.substr(0, cut)
	var check: String = rest.substr(cut + 1).to_upper()
	if check.length() != CHECK_CHARS or not _is_hex_text(check):
		return _failure("The code is incomplete — copy the whole OTL1-… string.")
	var payload: String = _b64_decode(body)
	if payload.is_empty():
		return _failure("The code is damaged and could not be read.")
	if _checksum(payload) != check:
		return _failure("The code failed its integrity check — a character may have been lost or changed.")
	return _parse_payload(payload)


# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------

static func _failure(message: String, format: String = FORMAT_OTL1) -> Dictionary:
	return {"ok": false, "cfg": {}, "error": message, "format": format, "skipped": PackedStringArray()}


static func _strip_whitespace(text: String) -> String:
	var out: String = text.strip_edges()
	for ws in [" ", "	", "
", "", " "]:
		out = out.replace(ws, "")
	return out


static func _normalise(cfg: Dictionary) -> Dictionary:
	return {
		"length": clampf(snappedf(float(cfg.get("length", 6.0)), 0.5), LIMIT_LENGTH.x, LIMIT_LENGTH.y),
		"gap": clampf(snappedf(float(cfg.get("gap", 3.0)), 0.5), LIMIT_GAP.x, LIMIT_GAP.y),
		"thickness": clampf(snappedf(float(cfg.get("thickness", 2.0)), 0.5), LIMIT_THICKNESS.x, LIMIT_THICKNESS.y),
		"dot": bool(cfg.get("dot", true)),
		"color": _hex_from(cfg.get("color", DEFAULT_HEX)),
		"outline": bool(cfg.get("outline", true)),
	}


static func _payload_text(n: Dictionary) -> String:
	var parts: PackedStringArray = PackedStringArray([
		String.num(float(n.get("length", 6.0)), 1),
		String.num(float(n.get("gap", 3.0)), 1),
		String.num(float(n.get("thickness", 2.0)), 1),
		"1" if bool(n.get("dot", true)) else "0",
		str(n.get("color", DEFAULT_HEX)),
		"1" if bool(n.get("outline", true)) else "0",
	])
	return FIELD_SEP.join(parts)


static func _parse_payload(payload: String) -> Dictionary:
	var parts: PackedStringArray = payload.split(FIELD_SEP)
	if parts.size() != FIELD_COUNT:
		return _failure("The code doesn't contain a crosshair pattern.")
	if not parts[0].is_valid_float() or not parts[1].is_valid_float() or not parts[2].is_valid_float():
		return _failure("The code doesn't contain a crosshair pattern.")
	var length: float = snappedf(parts[0].to_float(), 0.5)
	var gap: float = snappedf(parts[1].to_float(), 0.5)
	var thickness: float = snappedf(parts[2].to_float(), 0.5)
	if length < LIMIT_LENGTH.x or length > LIMIT_LENGTH.y:
		return _failure("The length value in this code is out of range (0–20 px).")
	if gap < LIMIT_GAP.x or gap > LIMIT_GAP.y:
		return _failure("The gap value in this code is out of range (0–20 px).")
	if thickness < LIMIT_THICKNESS.x or thickness > LIMIT_THICKNESS.y:
		return _failure("The thickness value in this code is out of range (1–8 px).")
	if parts[3] != "0" and parts[3] != "1":
		return _failure("The dot setting in this code is invalid.")
	if parts[5] != "0" and parts[5] != "1":
		return _failure("The outline setting in this code is invalid.")
	var hex: String = parts[4].to_lower()
	if hex.length() != 6 or not _is_hex_text(hex):
		return _failure("The colour value in this code is invalid.")
	var cfg: Dictionary = {
		"length": length,
		"gap": gap,
		"thickness": thickness,
		"dot": parts[3] == "1",
		"color": Color.html(hex),
		"outline": parts[5] == "1",
	}
	return {"ok": true, "cfg": cfg, "error": "", "format": FORMAT_OTL1, "skipped": PackedStringArray()}


static func _hex_from(raw: Variant) -> String:
	if raw is Color:
		return (raw as Color).to_html(false).to_lower()
	if raw is String:
		var s: String = (raw as String).strip_edges().trim_prefix("#").to_lower()
		if s.length() == 8:
			s = s.substr(0, 6)
		if s.length() == 6 and _is_hex_text(s):
			return s
	return DEFAULT_HEX


static func _is_hex_digit(c: String) -> bool:
	var l: String = c.to_lower()
	return (l >= "0" and l <= "9") or (l >= "a" and l <= "f")


static func _is_hex_text(s: String) -> bool:
	if s.is_empty():
		return false
	for i in s.length():
		if not _is_hex_digit(s[i]):
			return false
	return true


static func _checksum(payload: String) -> String:
	return payload.sha256_text().substr(0, CHECK_CHARS).to_upper()


static func _b64_encode(text: String) -> String:
	if text.is_empty():
		return ""
	return Marshalls.raw_to_base64(text.to_utf8_buffer()).replace("+", "-").replace("/", "_").replace("=", "")


## Strict URL-safe base64 decode: rejects foreign characters and non-canonical padding bits.
static func _b64_decode(body: String) -> String:
	if body.is_empty():
		return ""
	for i in body.length():
		var c: String = body[i]
		var ok: bool = (c >= "A" and c <= "Z") or (c >= "a" and c <= "z") or (c >= "0" and c <= "9") or c == "-" or c == "_"
		if not ok:
			return ""
	var std: String = body.replace("-", "+").replace("_", "/")
	while std.length() % 4 != 0:
		std += "="
	var raw: PackedByteArray = Marshalls.base64_to_raw(std)
	if raw.is_empty():
		return ""
	var text: String = raw.get_string_from_utf8()
	if _b64_encode(text) != body:
		return ""
	return text


# ---------------------------------------------------------------------------
# Profile codes ("0;s;1;P;c;5;0l;4;…")
# ---------------------------------------------------------------------------

## Keys that identify a capital S as the sniper-scope section marker rather than a
## literal key inside another section (mirrors the community-documented grammar).
static func _is_sniper_key(token: String) -> bool:
	for k in PROFILE_SNIPER_KEYS:
		if token == k:
			return true
	return false


## Fresh primary-reticle state with the format's implicit defaults.
static func _profile_defaults() -> Dictionary:
	return {
		"color_preset": 0,
		"custom_hex": "000000",
		"outlines": true,
		"outline_thickness": 1.0,
		"outline_opacity": 0.5,
		"dot": false,
		"dot_thickness": 2.0,
		"dot_opacity": 1.0,
		"inner_show": true,
		"inner_thickness": 2.0,
		"inner_length": 6.0,
		"inner_vertical": null,
		"inner_offset": 3.0,
		"inner_opacity": 0.8,
		"inner_movement": false,
		"inner_firing": true,
		"outer_show": true,
		"outer_thickness": 2.0,
		"outer_length": 2.0,
		"outer_vertical": null,
		"outer_opacity": 0.35,
	}


static func _profile_bool(val: String) -> int:
	if val == "0":
		return 0
	if val == "1":
		return 1
	return -1


static func _profile_float(val: String) -> float:
	if not val.is_valid_float():
		return NAN
	var f: float = val.to_float()
	if is_nan(f) or is_inf(f):
		return NAN
	return f


## Apply one key;value pair to the primary reticle. Returns "" on success (unknown
## keys are ignored, like the format does) or a short error fragment.
static func _profile_apply(ret: Dictionary, key: String, val: String) -> String:
	match key:
		"s", "p", "f", "m", "0m", "0f", "1m", "1f":
			# Format flags / error-growth switches we validate but do not draw.
			if _profile_bool(val) < 0:
				return "expected 0 or 1 for \"%s\" but got \"%s\"" % [key, val.substr(0, 12)]
			if key == "0m":
				ret["inner_movement"] = _profile_bool(val) == 1
			elif key == "0f":
				ret["inner_firing"] = _profile_bool(val) == 1
			return ""
		"h":
			if _profile_bool(val) < 0:
				return "expected 0 or 1 for \"h\" but got \"%s\"" % val.substr(0, 12)
			ret["outlines"] = _profile_bool(val) == 1
			return ""
		"d":
			if _profile_bool(val) < 0:
				return "expected 0 or 1 for \"d\" but got \"%s\"" % val.substr(0, 12)
			ret["dot"] = _profile_bool(val) == 1
			return ""
		"0b", "1b":
			if _profile_bool(val) < 0:
				return "expected 0 or 1 for \"%s\" but got \"%s\"" % [key, val.substr(0, 12)]
			ret["inner_show" if key == "0b" else "outer_show"] = _profile_bool(val) == 1
			return ""
		"0g", "1g":
			if _profile_bool(val) < 0:
				return "expected 0 or 1 for \"%s\" but got \"%s\"" % [key, val.substr(0, 12)]
			var pre: String = "inner_" if key == "0g" else "outer_"
			if _profile_bool(val) == 0 and ret[pre + "vertical"] == null:
				ret[pre + "vertical"] = float(ret[pre + "length"])
			return ""
		"c":
			if not val.is_valid_int():
				return "colour preset \"%s\" isn't valid (expected 0-8)" % val.substr(0, 12)
			var preset: int = val.to_int()
			if preset < 0 or preset > 8:
				return "colour preset \"%s\" isn't valid (expected 0-8)" % val.substr(0, 12)
			ret["color_preset"] = preset
			return ""
		"u":
			var clean: String = val.strip_edges().trim_prefix("#").to_lower()
			if (clean.length() != 6 and clean.length() != 8) or not _is_hex_text(clean):
				return "custom colour \"%s\" isn't valid (expected 6 or 8 hex digits)" % val.substr(0, 12)
			ret["custom_hex"] = clean.substr(0, 6)
			return ""
		"t", "o", "z", "a", "0t", "0l", "0v", "0o", "0a", "0s", "0e", "1t", "1l", "1v", "1o", "1a", "1s", "1e":
			var f: float = _profile_float(val)
			if is_nan(f):
				return "\"%s\" isn't a valid number for \"%s\"" % [val.substr(0, 12), key]
			match key:
				"t":
					ret["outline_thickness"] = clampf(f, 1.0, 6.0)
				"o":
					ret["outline_opacity"] = clampf(f, 0.0, 1.0)
				"z":
					ret["dot_thickness"] = clampf(f, 1.0, 10.0)
				"a":
					ret["dot_opacity"] = clampf(f, 0.0, 1.0)
				"0t":
					ret["inner_thickness"] = clampf(f, 0.0, 10.0)
				"0l":
					ret["inner_length"] = clampf(f, 0.0, 20.0)
				"0v":
					ret["inner_vertical"] = clampf(f, 0.0, 20.0)
				"0o":
					ret["inner_offset"] = clampf(f, 0.0, 20.0)
				"0a":
					ret["inner_opacity"] = clampf(f, 0.0, 1.0)
				"1t":
					ret["outer_thickness"] = clampf(f, 0.0, 10.0)
				"1l":
					ret["outer_length"] = clampf(f, 0.0, 20.0)
				"1v":
					ret["outer_vertical"] = clampf(f, 0.0, 20.0)
				"1o":
					ret["outer_offset"] = clampf(f, 0.0, 20.0)
				"1a":
					ret["outer_opacity"] = clampf(f, 0.0, 1.0)
				_:
					pass  # error-growth scales (0s/0e/1s/1e) have no equivalent here
			return ""
		_:
			return ""


## Decode a semicolon-separated profile code and map its primary reticle onto this
## app's {length, gap, thickness, dot, color, outline} crosshair config.
static func _decode_profile(code: String) -> Dictionary:
	var tokens: PackedStringArray = code.split(PROFILE_SEP, false)
	if tokens.is_empty():
		return _failure("Paste a crosshair code to import.", FORMAT_VALORANT)
	if tokens[0] != PROFILE_VERSION:
		var shown_tag: String = tokens[0].substr(0, 8)
		return _failure("Profile code version \"%s\" isn't supported — these codes start with 0;." % shown_tag, FORMAT_VALORANT)

	var primary: Dictionary = _profile_defaults()
	var section: String = "global"
	var has_ads: bool = false
	var has_sniper: bool = false
	var idx: int = 1
	while idx < tokens.size():
		var token: String = tokens[idx]
		if token == "P":
			section = "primary"
			idx += 1
			continue
		if token == "A":
			section = "ads"
			has_ads = true
			idx += 1
			continue
		if token == "S" and (section == "global" or idx + 1 >= tokens.size() or _is_sniper_key(tokens[idx + 1])):
			section = "sniper"
			has_sniper = true
			idx += 1
			continue
		if idx + 1 >= tokens.size():
			return _failure("The profile code is incomplete — \"%s\" has no value after it." % token.substr(0, 12), FORMAT_VALORANT)
		var key: String = token
		var val: String = tokens[idx + 1]
		idx += 2
		if section == "ads" or section == "sniper":
			continue
		var err: String = _profile_apply(primary, key, val)
		if not err.is_empty():
			return _failure("The profile code is invalid: %s." % err, FORMAT_VALORANT)

	# --- Map the primary reticle onto this app's crosshair settings. ---
	var inner_opacity: float = float(primary["inner_opacity"])
	var inner_thick: float = float(primary["inner_thickness"])
	var inner_len: float = float(primary["inner_length"])
	var inner_vert: float = inner_len if primary["inner_vertical"] == null else float(primary["inner_vertical"])
	var lines_visible: bool = bool(primary["inner_show"]) and inner_opacity > 0.0 and inner_thick > 0.0 and maxf(inner_len, inner_vert) > 0.0
	var out_length: float = 0.0
	if lines_visible:
		out_length = snappedf(clampf(maxf(inner_len, inner_vert), LIMIT_LENGTH.x, LIMIT_LENGTH.y), 0.5)
	var out_thickness: float = snappedf(clampf(inner_thick, LIMIT_THICKNESS.x, LIMIT_THICKNESS.y), 0.5)
	var out_gap: float = snappedf(clampf(float(primary["inner_offset"]), LIMIT_GAP.x, LIMIT_GAP.y), 0.5)
	var dot_on: bool = bool(primary["dot"]) and float(primary["dot_opacity"]) > 0.0
	var outline_on: bool = bool(primary["outlines"]) and float(primary["outline_opacity"]) > 0.0
	var preset: int = int(primary["color_preset"])
	var hex: String = str(primary["custom_hex"])
	if preset >= 0 and preset < PROFILE_COLOR_PRESETS.size():
		hex = PROFILE_COLOR_PRESETS[preset]

	# --- Tell the player exactly which profile features this app does not draw. ---
	var skipped: PackedStringArray = PackedStringArray()
	if bool(primary["outer_show"]) and float(primary["outer_opacity"]) > 0.0 and float(primary["outer_thickness"]) > 0.0:
		var outer_len: float = float(primary["outer_length"])
		if primary["outer_vertical"] != null:
			outer_len = maxf(outer_len, float(primary["outer_vertical"]))
		if outer_len > 0.0:
			skipped.append("outer lines")
	if lines_visible:
		if inner_opacity < 0.999:
			skipped.append("line opacity")
		if not is_equal_approx(inner_len, inner_vert):
			skipped.append("vertical line length")
		if bool(primary["inner_movement"]):
			skipped.append("movement error")
		if bool(primary["inner_firing"]):
			skipped.append("firing error")
	if outline_on and (not is_equal_approx(float(primary["outline_thickness"]), 1.0) or float(primary["outline_opacity"]) < 0.999):
		skipped.append("outline thickness/opacity")
	if dot_on and (not is_equal_approx(float(primary["dot_thickness"]), 2.0) or float(primary["dot_opacity"]) < 0.999):
		skipped.append("dot thickness/opacity")
	if has_ads:
		skipped.append("ADS crosshair")
	if has_sniper:
		skipped.append("sniper scope crosshair")

	var cfg: Dictionary = {
		"length": out_length,
		"gap": out_gap,
		"thickness": out_thickness,
		"dot": dot_on,
		"color": Color.html(hex),
		"outline": outline_on,
	}
	return {"ok": true, "cfg": cfg, "error": "", "format": FORMAT_VALORANT, "skipped": skipped}
