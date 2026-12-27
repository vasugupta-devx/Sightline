extends SceneTree
## Headless unit test for OTLCrosshairCode (own OTL1 share-code format).
##   godot --headless --path godot --script res://tests/crosshair_code_test.gd

const Codec = preload("res://ui/crosshair_code.gd")
const SWATCHES: Array[String] = ["ffb020", "38d3f2", "e8ecf2", "3ddc97", "ff5ac8", "ff5c6c"]

var _checks: int = 0
var _failures: int = 0


func _check(cond: bool, label: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		print("FAIL ", label)


func _cfg(length: float, gap: float, thickness: float, dot: bool, color: Variant, outline: bool) -> Dictionary:
	return {"length": length, "gap": gap, "thickness": thickness, "dot": dot, "color": color, "outline": outline}


func _assert_roundtrip(cfg: Dictionary, label: String) -> String:
	var code: String = Codec.encode(cfg)
	var res: Dictionary = Codec.decode(code)
	_check(bool(res.get("ok", false)), label + ": decode ok")
	_check(str(res.get("error", "x")).is_empty(), label + ": no error")
	var got: Dictionary = res.get("cfg", {})
	_check(is_equal_approx(float(got.get("length", -1.0)), float(cfg["length"])), label + ": length")
	_check(is_equal_approx(float(got.get("gap", -1.0)), float(cfg["gap"])), label + ": gap")
	_check(is_equal_approx(float(got.get("thickness", -1.0)), float(cfg["thickness"])), label + ": thickness")
	_check(bool(got.get("dot", not bool(cfg["dot"]))) == bool(cfg["dot"]), label + ": dot")
	_check(bool(got.get("outline", not bool(cfg["outline"]))) == bool(cfg["outline"]), label + ": outline")
	var got_col: Variant = got.get("color", null)
	_check(got_col is Color and (got_col as Color).to_html(false) == (cfg["color"] as Color).to_html(false), label + ": colour")
	_check(Codec.encode(got) == code, label + ": canonical re-encode")
	return code


func _craft(payload: String) -> String:
	# Build a code with a VALID checksum around an arbitrary payload (tests range/format checks).
	return "OTL1-%s-%s" % [Codec._b64_encode(payload), Codec._checksum(payload)]


func _initialize() -> void:
	var default_cfg: Dictionary = _cfg(6.0, 3.0, 2.0, true, Color("ffb020"), true)
	var default_code: String = _assert_roundtrip(default_cfg, "defaults")
	print("DEFAULT_CODE ", default_code)
	_check(default_code.begins_with("OTL1-"), "prefix OTL1-")
	_check(default_code.length() <= 64, "code is compact")
	_check(Codec.encode(default_cfg) == default_code, "deterministic encode")
	_check(Codec.encode(_cfg(8.0, 3.0, 2.0, true, Color("ffb020"), true)) != default_code, "different length -> different code")

	# All six swatches, both toggle states, extremes of each range.
	for i in SWATCHES.size():
		_assert_roundtrip(_cfg(4.0 + float(i), 2.0 + float(i) * 0.5, 1.0 + float(i) * 0.5, i % 2 == 0, Color(SWATCHES[i]), i % 3 != 0), "swatch %d" % i)
	_assert_roundtrip(_cfg(0.0, 0.0, 1.0, false, Color("000000"), false), "minimums")
	_assert_roundtrip(_cfg(20.0, 20.0, 8.0, true, Color("ffffff"), true), "maximums")
	_assert_roundtrip(_cfg(10.5, 7.5, 3.5, false, Color("ff5ac8"), true), "half steps")
	_assert_roundtrip(_cfg(6.0, 3.0, 2.0, true, Color("12ab34"), false), "custom colour not in swatches")

	# Snapping + clamping on encode.
	var snapped: Dictionary = Codec.decode(Codec.encode(_cfg(6.3, 3.2, 2.4, true, Color("ffb020"), true))).get("cfg", {})
	_check(is_equal_approx(float(snapped.get("length", 0.0)), 6.5), "encode snaps 6.3 -> 6.5")
	_check(is_equal_approx(float(snapped.get("gap", 0.0)), 3.0), "encode snaps 3.2 -> 3.0")
	_check(is_equal_approx(float(snapped.get("thickness", 0.0)), 2.5), "encode snaps 2.4 -> 2.5")
	var clamped: Dictionary = Codec.decode(Codec.encode(_cfg(99.0, -4.0, 0.1, true, Color("ffb020"), true))).get("cfg", {})
	_check(is_equal_approx(float(clamped.get("length", 0.0)), 20.0), "encode clamps length to 20")
	_check(is_equal_approx(float(clamped.get("gap", 1.0)), 0.0), "encode clamps gap to 0")
	_check(is_equal_approx(float(clamped.get("thickness", 0.0)), 1.0), "encode clamps thickness to 1")
	var bad_color_enc: Dictionary = Codec.decode(Codec.encode(_cfg(6.0, 3.0, 2.0, true, "not-a-colour", true))).get("cfg", {})
	_check((bad_color_enc.get("color", Color.BLACK) as Color).to_html(false) == "ffb020", "encode falls back to default colour")
	# Dictionary passed by value semantics: encode never mutates the caller's dict.
	var caller_cfg: Dictionary = _cfg(6.3, 3.2, 2.4, true, Color("ffb020"), true)
	Codec.encode(caller_cfg)
	_check(is_equal_approx(float(caller_cfg["length"]), 6.3), "encode does not mutate input")

	# Whitespace tolerance and lowercase format tag.
	_check(bool(Codec.decode("  " + default_code + "\n").get("ok", false)), "surrounding whitespace accepted")
	_check(bool(Codec.decode(default_code.replace("-", " - ")).get("ok", false)), "inner spaces accepted")
	_check(bool(Codec.decode("\n" + default_code.substr(0, 12) + "\r\n" + default_code.substr(12) + "\t").get("ok", false)), "line breaks accepted")
	_check(bool(Codec.decode("otl1-" + default_code.substr(5)).get("ok", false)), "lowercase otl1- prefix accepted")

	# Empty / garbage input.
	var empties: Array[String] = ["", "   ", "\n\t"]
	for i in empties.size():
		var r: Dictionary = Codec.decode(empties[i])
		_check(not bool(r.get("ok", true)) and not str(r.get("error", "")).is_empty(), "empty rejected %d" % i)
	var garbage: Array[String] = ["hello", "OTL1", "OTL1-", "OTL1-abc", "OTL1-abc-", "OTL1--ABCD", "OTL1-!!!!-ABCD", "VALO-abc-1234", "OTL2-" + default_code.substr(5), "OTL1-" + "A".repeat(300)]
	for i in garbage.size():
		var r2: Dictionary = Codec.decode(garbage[i])
		_check(not bool(r2.get("ok", true)), "garbage rejected: " + garbage[i].substr(0, 20))
		_check(not str(r2.get("error", "")).is_empty(), "garbage has error text: " + garbage[i].substr(0, 20))

	# Tampering: every single-character change in the payload or check must fail.
	var tamper_hits: int = 0
	for pos in range(5, default_code.length()):
		var ch: String = default_code[pos]
		var alt: String = "A" if ch != "A" else "B"
		if ch == "-":
			alt = "B"
		var mutated: String = default_code.substr(0, pos) + alt + default_code.substr(pos + 1)
		if not bool(Codec.decode(mutated).get("ok", true)):
			tamper_hits += 1
	_check(tamper_hits == default_code.length() - 5, "every single-char mutation rejected (%d/%d)" % [tamper_hits, default_code.length() - 5])
	var truncated: Dictionary = Codec.decode(default_code.substr(0, default_code.length() - 1))
	_check(not bool(truncated.get("ok", true)), "truncated check rejected")
	var ext: Dictionary = Codec.decode(default_code + "0")
	_check(not bool(ext.get("ok", true)), "extended code rejected")
	var wrong_check: Dictionary = Codec.decode(default_code.substr(0, default_code.length() - 4) + ("0000" if not default_code.ends_with("0000") else "1111"))
	_check(not bool(wrong_check.get("ok", true)), "wrong check rejected")

	# Well-formed code (valid checksum) with out-of-range or malformed payload fields.
	var crafted_bad: Array[String] = [
		"21|3|2|1|ffb020|1", "-1|3|2|1|ffb020|1", "6|-1|2|1|ffb020|1", "6|21|2|1|ffb020|1",
		"6|3|0.5|1|ffb020|1", "6|3|9|1|ffb020|1", "6|3|2|2|ffb020|1", "6|3|2|1|ffb020|",
		"6|3|2|1|ffb02|1", "6|3|2|1|gggggg|1", "6|3|2|1|ffb0201|1", "6|3|2|1|ffb020",
		"a|3|2|1|ffb020|1", "6|3|2|1|ffb020|1|9", "", "6||2|1|ffb020|1", "nan|3|2|1|ffb020|1",
	]
	var crafted_msgs: Array[String] = []
	for i in crafted_bad.size():
		var rc: Dictionary = Codec.decode(_craft(crafted_bad[i]))
		_check(not bool(rc.get("ok", true)), "crafted payload rejected: " + crafted_bad[i])
		crafted_msgs.append(str(rc.get("error", "")))
		_check(not str(rc.get("error", "")).is_empty(), "crafted payload has error: " + crafted_bad[i])

	# Well-formed code with a canonical payload still decodes, and snaps off-grid values.
	var on_grid: Dictionary = Codec.decode(_craft("6|3|2|1|FFB020|1"))
	_check(bool(on_grid.get("ok", false)), "hand-built canonical payload accepted (uppercase hex)")
	_check((on_grid.get("cfg", {}).get("color", Color.BLACK) as Color).to_html(false) == "ffb020", "uppercase hex decoded")
	var off_grid: Dictionary = Codec.decode(_craft("6.2|3.1|2.4|0|ffb020|0"))
	_check(bool(off_grid.get("ok", false)), "off-grid payload still decodes")
	var og: Dictionary = off_grid.get("cfg", {})
	_check(is_equal_approx(float(og.get("length", 0.0)), 6.0) and is_equal_approx(float(og.get("gap", 0.0)), 3.0) and is_equal_approx(float(og.get("thickness", 0.0)), 2.5), "off-grid values snap to 0.5 grid")
	# A non-canonical base64 tail (extra padding bits set) must be rejected.
	var payload_text: String = "6|3|2|1|ffb020|1"
	var b64: String = Codec._b64_encode(payload_text)
	_check(bool(Codec.decode("OTL1-" + b64 + "-" + Codec._checksum(payload_text)).get("ok", false)), "canonical payload decodes")
	var alphabet: String = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
	var last: String = b64[b64.length() - 1]
	var last_idx: int = alphabet.find(last)
	var alt_last: String = alphabet[last_idx ^ 1]
	var noncanon: String = b64.substr(0, b64.length() - 1) + alt_last
	var nc: Dictionary = Codec.decode("OTL1-" + noncanon + "-" + Codec._checksum(payload_text))
	_check(not bool(nc.get("ok", true)), "non-canonical base64 tail rejected")

	# Every error message is human-readable (non-empty, starts with uppercase unless it's a fragment).
	for i in crafted_msgs.size():
		_check(crafted_msgs[i].length() >= 12, "error message length ok: " + crafted_bad[i])

	if _failures == 0:
		print("CROSSHAIR CODE TEST PASS checks=%d" % _checks)
	else:
		print("CROSSHAIR CODE TEST FAIL failures=%d checks=%d" % [_failures, _checks])
	quit(1 if _failures > 0 else 0)
