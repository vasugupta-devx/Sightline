/*
 * Sightline Playground — client-side logic (no network, no telemetry).
 *
 * Codec: line-for-line port of godot/ui/crosshair_code.gd
 *        (OTL1-... share codes and semicolon-separated profile codes).
 * Math:  port of crates/input_cal/src/sensitivity.rs (cm/360, eDPI, transfer).
 * Game data: copied from content/games.toml (yaw, unit, range, confidence).
 * Everything here is plain-text parsing and arithmetic done in the browser.
 */
(function (global) {
  "use strict";

  /* ===================================================================== *
   * SHA-256 (synchronous, UTF-8 text -> lowercase hex)
   * ===================================================================== */
  const SHA256_K = new Uint32Array([
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
  ]);

  function rotr(x, n) {
    return (x >>> n) | (x << (32 - n));
  }

  function sha256Hex(text) {
    const data = new TextEncoder().encode(String(text));
    const len = data.length;
    const total = Math.ceil((len + 9) / 64) * 64;
    const msg = new Uint8Array(total);
    msg.set(data);
    msg[len] = 0x80;
    const dv = new DataView(msg.buffer);
    const bitLen = len * 8;
    dv.setUint32(total - 8, Math.floor(bitLen / 0x100000000), false);
    dv.setUint32(total - 4, bitLen >>> 0, false);
    const h = new Uint32Array([
      0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
    ]);
    const w = new Uint32Array(64);
    for (let off = 0; off < total; off += 64) {
      for (let i = 0; i < 16; i++) {
        w[i] = dv.getUint32(off + i * 4, false);
      }
      for (let i = 16; i < 64; i++) {
        const s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
        const s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) >>> 0;
      }
      let a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], k = h[7];
      for (let i = 0; i < 64; i++) {
        const S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        const ch = (e & f) ^ (~e & g);
        const t1 = (k + S1 + ch + SHA256_K[i] + w[i]) >>> 0;
        const S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        const maj = (a & b) ^ (a & c) ^ (b & c);
        const t2 = (S0 + maj) >>> 0;
        k = g; g = f; f = e; e = (d + t1) >>> 0; d = c; c = b; b = a; a = (t1 + t2) >>> 0;
      }
      h[0] = (h[0] + a) >>> 0; h[1] = (h[1] + b) >>> 0; h[2] = (h[2] + c) >>> 0; h[3] = (h[3] + d) >>> 0;
      h[4] = (h[4] + e) >>> 0; h[5] = (h[5] + f) >>> 0; h[6] = (h[6] + g) >>> 0; h[7] = (h[7] + k) >>> 0;
    }
    let out = "";
    for (let i = 0; i < 8; i++) {
      out += ("00000000" + h[i].toString(16)).slice(-8);
    }
    return out;
  }

  /* ===================================================================== *
   * Crosshair codec — port of godot/ui/crosshair_code.gd
   * ===================================================================== */
  const PREFIX = "OTL1-";
  const SEP = "-";
  const FIELD_SEP = "|";
  const FIELD_COUNT = 6;
  const CHECK_CHARS = 4;
  const MAX_INPUT_CHARS = 256;
  const LIMIT_LENGTH = [0, 20];
  const LIMIT_GAP = [0, 20];
  const LIMIT_THICKNESS = [1, 8];
  const DEFAULT_HEX = "ffb020";
  const FORMAT_OTL1 = "otl1";
  const FORMAT_VALORANT = "valorant";
  const PROFILE_VERSION = "0";
  const PROFILE_SEP = ";";
  /* Colour presets 0-7 of profile codes (8 = custom hex in the "u" key). */
  const PROFILE_COLOR_PRESETS = ["ffffff", "00ff00", "7fff00", "dfff00", "ffff00", "00ffff", "ff00ff", "ff0000"];
  /* Single-letter keys that may follow a capital S inside a sniper section. */
  const PROFILE_SNIPER_KEYS = ["c", "u", "d", "z", "a", "s", "h", "t", "o"];
  const PROFILE_NUMERIC_KEYS = [
    "t", "o", "z", "a", "0t", "0l", "0v", "0o", "0a", "0s", "0e",
    "1t", "1l", "1v", "1o", "1a", "1s", "1e"
  ];
  const FLOAT_RE = /^[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?$/;
  const INT_RE = /^[+-]?\d+$/;
  const HEX_RE = /^[0-9a-f]+$/;

  function stripWhitespace(text) {
    return String(text == null ? "" : text).trim().replace(/[ \t\n\r\u00a0]/g, "");
  }

  function clamp(v, lo, hi) {
    return Math.min(Math.max(v, lo), hi);
  }

  function snap05(v) {
    return Math.round(v * 2) / 2;
  }

  function isValidFloat(s) {
    return typeof s === "string" && FLOAT_RE.test(s);
  }

  function isValidInt(s) {
    return typeof s === "string" && INT_RE.test(s);
  }

  function isHexText(s) {
    return typeof s === "string" && s.length > 0 && HEX_RE.test(s.toLowerCase());
  }

  function isEqualApprox(a, b) {
    return Math.abs(a - b) < 0.00001 * Math.max(1, Math.max(Math.abs(a), Math.abs(b)));
  }

  function checksum(payload) {
    return sha256Hex(payload).slice(0, CHECK_CHARS).toUpperCase();
  }

  function b64UrlEncode(text) {
    if (!text) return "";
    const bytes = new TextEncoder().encode(text);
    let bin = "";
    for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
    return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  }

  /* Strict URL-safe base64 decode: rejects foreign characters and non-canonical padding bits. */
  function b64UrlDecode(body) {
    if (!body) return "";
    if (!/^[A-Za-z0-9_-]+$/.test(body)) return "";
    let std = body.replace(/-/g, "+").replace(/_/g, "/");
    while (std.length % 4 !== 0) std += "=";
    let raw;
    try {
      raw = atob(std);
    } catch (e) {
      return "";
    }
    if (!raw.length) return "";
    const bytes = new Uint8Array(raw.length);
    for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
    let text;
    try {
      text = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
    } catch (e) {
      return "";
    }
    if (b64UrlEncode(text) !== body) return "";
    return text;
  }

  function hexFrom(raw) {
    if (typeof raw === "string") {
      let s = raw.trim().replace(/^#/, "").toLowerCase();
      if (s.length === 8) s = s.slice(0, 6);
      if (s.length === 6 && isHexText(s)) return s;
    }
    return DEFAULT_HEX;
  }

  function normalise(cfg) {
    const num = (v, d) => {
      const n = Number(v);
      return Number.isFinite(n) ? n : d;
    };
    return {
      length: clamp(snap05(num(cfg.length, 6)), LIMIT_LENGTH[0], LIMIT_LENGTH[1]),
      gap: clamp(snap05(num(cfg.gap, 3)), LIMIT_GAP[0], LIMIT_GAP[1]),
      thickness: clamp(snap05(num(cfg.thickness, 2)), LIMIT_THICKNESS[0], LIMIT_THICKNESS[1]),
      dot: cfg.dot === undefined ? true : Boolean(cfg.dot),
      color: hexFrom(cfg.color === undefined ? DEFAULT_HEX : cfg.color),
      outline: cfg.outline === undefined ? true : Boolean(cfg.outline)
    };
  }

  function payloadText(n) {
    return [
      Number(n.length).toFixed(1),
      Number(n.gap).toFixed(1),
      Number(n.thickness).toFixed(1),
      n.dot ? "1" : "0",
      n.color,
      n.outline ? "1" : "0"
    ].join(FIELD_SEP);
  }

  /* Crosshair config -> share code, e.g. "OTL1-M3wzfDItZmZiMDIwfDE-1A2B". */
  function encode(cfg) {
    const n = normalise(cfg || {});
    const payload = payloadText(n);
    return PREFIX + b64UrlEncode(payload) + SEP + checksum(payload);
  }

  /* True when raw looks like a semicolon-separated profile code. */
  function isProfileCode(raw) {
    const code = stripWhitespace(raw);
    if (code === PROFILE_VERSION) return true;
    const cut = code.indexOf(PROFILE_SEP);
    if (cut <= 0 || cut > 3) return false;
    const tag = code.slice(0, cut);
    for (let i = 0; i < tag.length; i++) {
      if (tag[i] < "0" || tag[i] > "9") return false;
    }
    return true;
  }

  function failure(message, format) {
    return { ok: false, cfg: null, error: message, format: format || FORMAT_OTL1, skipped: [] };
  }

  function parsePayload(payload) {
    const parts = payload.split(FIELD_SEP);
    if (parts.length !== FIELD_COUNT || !isValidFloat(parts[0]) || !isValidFloat(parts[1]) || !isValidFloat(parts[2])) {
      return failure("The code doesn't contain a crosshair pattern.");
    }
    const length = snap05(parseFloat(parts[0]));
    const gap = snap05(parseFloat(parts[1]));
    const thickness = snap05(parseFloat(parts[2]));
    if (length < LIMIT_LENGTH[0] || length > LIMIT_LENGTH[1]) {
      return failure("The length value in this code is out of range (0–20 px).");
    }
    if (gap < LIMIT_GAP[0] || gap > LIMIT_GAP[1]) {
      return failure("The gap value in this code is out of range (0–20 px).");
    }
    if (thickness < LIMIT_THICKNESS[0] || thickness > LIMIT_THICKNESS[1]) {
      return failure("The thickness value in this code is out of range (1–8 px).");
    }
    if (parts[3] !== "0" && parts[3] !== "1") return failure("The dot setting in this code is invalid.");
    if (parts[5] !== "0" && parts[5] !== "1") return failure("The outline setting in this code is invalid.");
    const hex = parts[4].toLowerCase();
    if (hex.length !== 6 || !isHexText(hex)) return failure("The colour value in this code is invalid.");
    return {
      ok: true,
      cfg: { length: length, gap: gap, thickness: thickness, dot: parts[3] === "1", color: hex, outline: parts[5] === "1" },
      error: "",
      format: FORMAT_OTL1,
      skipped: []
    };
  }

  /* Share code or profile code -> {ok, cfg, error, format, skipped}. */
  function decode(raw) {
    const code = stripWhitespace(raw);
    if (!code) return failure("Paste a crosshair code to import.");
    if (code.length > MAX_INPUT_CHARS) return failure("That text is too long to be a crosshair code.");
    if (!code.toUpperCase().startsWith(PREFIX)) {
      if (isProfileCode(code)) return decodeProfile(code);
      return failure("That isn't a crosshair code — paste an OTL1-… share code or a profile code like 0;s;1;P;… .");
    }
    const rest = code.slice(PREFIX.length);
    const cut = rest.lastIndexOf(SEP);
    if (cut <= 0) return failure("The code is incomplete — copy the whole OTL1-… string.");
    const body = rest.slice(0, cut);
    const check = rest.slice(cut + 1).toUpperCase();
    if (check.length !== CHECK_CHARS || !isHexText(check)) {
      return failure("The code is incomplete — copy the whole OTL1-… string.");
    }
    const payload = b64UrlDecode(body);
    if (!payload) return failure("The code is damaged and could not be read.");
    if (checksum(payload) !== check) {
      return failure("The code failed its integrity check — a character may have been lost or changed.");
    }
    return parsePayload(payload);
  }

  /* ------------------------- profile codes ------------------------- */

  function isSniperKey(token) {
    return PROFILE_SNIPER_KEYS.indexOf(token) !== -1;
  }

  function profileDefaults() {
    return {
      color_preset: 0,
      custom_hex: "000000",
      outlines: true,
      outline_thickness: 1.0,
      outline_opacity: 0.5,
      dot: false,
      dot_thickness: 2.0,
      dot_opacity: 1.0,
      inner_show: true,
      inner_thickness: 2.0,
      inner_length: 6.0,
      inner_vertical: null,
      inner_offset: 3.0,
      inner_opacity: 0.8,
      inner_movement: false,
      inner_firing: true,
      outer_show: true,
      outer_thickness: 2.0,
      outer_length: 2.0,
      outer_vertical: null,
      outer_opacity: 0.35
    };
  }

  function profileBool(val) {
    if (val === "0") return 0;
    if (val === "1") return 1;
    return -1;
  }

  function profileFloat(val) {
    if (!isValidFloat(val)) return NaN;
    const f = parseFloat(val);
    if (!Number.isFinite(f)) return NaN;
    return f;
  }

  /* Apply one key;value pair to the primary reticle. Returns "" on success. */
  function profileApply(ret, key, val) {
    switch (key) {
      case "s": case "p": case "f": case "m": case "0m": case "0f": case "1m": case "1f":
        if (profileBool(val) < 0) {
          return 'expected 0 or 1 for "' + key + '" but got "' + val.slice(0, 12) + '"';
        }
        if (key === "0m") ret.inner_movement = profileBool(val) === 1;
        else if (key === "0f") ret.inner_firing = profileBool(val) === 1;
        return "";
      case "h":
        if (profileBool(val) < 0) return 'expected 0 or 1 for "h" but got "' + val.slice(0, 12) + '"';
        ret.outlines = profileBool(val) === 1;
        return "";
      case "d":
        if (profileBool(val) < 0) return 'expected 0 or 1 for "d" but got "' + val.slice(0, 12) + '"';
        ret.dot = profileBool(val) === 1;
        return "";
      case "0b": case "1b":
        if (profileBool(val) < 0) return 'expected 0 or 1 for "' + key + '" but got "' + val.slice(0, 12) + '"';
        ret[key === "0b" ? "inner_show" : "outer_show"] = profileBool(val) === 1;
        return "";
      case "0g": case "1g": {
        if (profileBool(val) < 0) return 'expected 0 or 1 for "' + key + '" but got "' + val.slice(0, 12) + '"';
        const pre = key === "0g" ? "inner_" : "outer_";
        if (profileBool(val) === 0 && ret[pre + "vertical"] === null) {
          ret[pre + "vertical"] = Number(ret[pre + "length"]);
        }
        return "";
      }
      case "c": {
        if (!isValidInt(val)) return 'colour preset "' + val.slice(0, 12) + '" isn\'t valid (expected 0-8)';
        const preset = parseInt(val, 10);
        if (preset < 0 || preset > 8) return 'colour preset "' + val.slice(0, 12) + '" isn\'t valid (expected 0-8)';
        ret.color_preset = preset;
        return "";
      }
      case "u": {
        const clean = val.trim().replace(/^#/, "").toLowerCase();
        if ((clean.length !== 6 && clean.length !== 8) || !isHexText(clean)) {
          return 'custom colour "' + val.slice(0, 12) + '" isn\'t valid (expected 6 or 8 hex digits)';
        }
        ret.custom_hex = clean.slice(0, 6);
        return "";
      }
      default:
        break;
    }
    if (PROFILE_NUMERIC_KEYS.indexOf(key) === -1) return "";
    const f = profileFloat(val);
    if (Number.isNaN(f)) return '"' + val.slice(0, 12) + '" isn\'t a valid number for "' + key + '"';
    switch (key) {
      case "t": ret.outline_thickness = clamp(f, 1, 6); break;
      case "o": ret.outline_opacity = clamp(f, 0, 1); break;
      case "z": ret.dot_thickness = clamp(f, 1, 10); break;
      case "a": ret.dot_opacity = clamp(f, 0, 1); break;
      case "0t": ret.inner_thickness = clamp(f, 0, 10); break;
      case "0l": ret.inner_length = clamp(f, 0, 20); break;
      case "0v": ret.inner_vertical = clamp(f, 0, 20); break;
      case "0o": ret.inner_offset = clamp(f, 0, 20); break;
      case "0a": ret.inner_opacity = clamp(f, 0, 1); break;
      case "1t": ret.outer_thickness = clamp(f, 0, 10); break;
      case "1l": ret.outer_length = clamp(f, 0, 20); break;
      case "1v": ret.outer_vertical = clamp(f, 0, 20); break;
      case "1o": ret.outer_offset = clamp(f, 0, 20); break;
      case "1a": ret.outer_opacity = clamp(f, 0, 1); break;
      default: break; /* error-growth scales (0s/0e/1s/1e) have no equivalent here */
    }
    return "";
  }

  function decodeProfile(code) {
    const tokens = code.split(PROFILE_SEP).filter(function (t) { return t !== ""; });
    if (!tokens.length) return failure("Paste a crosshair code to import.", FORMAT_VALORANT);
    if (tokens[0] !== PROFILE_VERSION) {
      return failure('Profile code version "' + tokens[0].slice(0, 8) + '" isn\'t supported — these codes start with 0;.', FORMAT_VALORANT);
    }
    const primary = profileDefaults();
    let section = "global";
    let hasAds = false;
    let hasSniper = false;
    let idx = 1;
    while (idx < tokens.length) {
      const token = tokens[idx];
      if (token === "P") { section = "primary"; idx += 1; continue; }
      if (token === "A") { section = "ads"; hasAds = true; idx += 1; continue; }
      if (token === "S" && (section === "global" || idx + 1 >= tokens.length || isSniperKey(tokens[idx + 1]))) {
        section = "sniper";
        hasSniper = true;
        idx += 1;
        continue;
      }
      if (idx + 1 >= tokens.length) {
        return failure('The profile code is incomplete — "' + token.slice(0, 12) + '" has no value after it.', FORMAT_VALORANT);
      }
      const key = token;
      const val = tokens[idx + 1];
      idx += 2;
      if (section === "ads" || section === "sniper") continue;
      const err = profileApply(primary, key, val);
      if (err) return failure("The profile code is invalid: " + err + ".", FORMAT_VALORANT);
    }

    /* Map the primary reticle onto Sightline's crosshair settings. */
    const innerOpacity = Number(primary.inner_opacity);
    const innerThick = Number(primary.inner_thickness);
    const innerLen = Number(primary.inner_length);
    const innerVert = primary.inner_vertical === null ? innerLen : Number(primary.inner_vertical);
    const linesVisible = Boolean(primary.inner_show) && innerOpacity > 0 && innerThick > 0 && Math.max(innerLen, innerVert) > 0;
    let outLength = 0;
    if (linesVisible) outLength = snap05(clamp(Math.max(innerLen, innerVert), LIMIT_LENGTH[0], LIMIT_LENGTH[1]));
    const outThickness = snap05(clamp(innerThick, LIMIT_THICKNESS[0], LIMIT_THICKNESS[1]));
    const outGap = snap05(clamp(Number(primary.inner_offset), LIMIT_GAP[0], LIMIT_GAP[1]));
    const dotOn = Boolean(primary.dot) && Number(primary.dot_opacity) > 0;
    const outlineOn = Boolean(primary.outlines) && Number(primary.outline_opacity) > 0;
    const preset = Number(primary.color_preset);
    let hex = String(primary.custom_hex);
    if (preset >= 0 && preset < PROFILE_COLOR_PRESETS.length) hex = PROFILE_COLOR_PRESETS[preset];

    /* Tell the player exactly which profile features this app does not draw. */
    const skipped = [];
    if (primary.outer_show && Number(primary.outer_opacity) > 0 && Number(primary.outer_thickness) > 0) {
      let outerLen = Number(primary.outer_length);
      if (primary.outer_vertical !== null) outerLen = Math.max(outerLen, Number(primary.outer_vertical));
      if (outerLen > 0) skipped.push("outer lines");
    }
    if (linesVisible) {
      if (innerOpacity < 0.999) skipped.push("line opacity");
      if (!isEqualApprox(innerLen, innerVert)) skipped.push("vertical line length");
      if (primary.inner_movement) skipped.push("movement error");
      if (primary.inner_firing) skipped.push("firing error");
    }
    if (outlineOn && (!isEqualApprox(Number(primary.outline_thickness), 1.0) || Number(primary.outline_opacity) < 0.999)) {
      skipped.push("outline thickness/opacity");
    }
    if (dotOn && (!isEqualApprox(Number(primary.dot_thickness), 2.0) || Number(primary.dot_opacity) < 0.999)) {
      skipped.push("dot thickness/opacity");
    }
    if (hasAds) skipped.push("ADS crosshair");
    if (hasSniper) skipped.push("sniper scope crosshair");

    return {
      ok: true,
      cfg: { length: outLength, gap: outGap, thickness: outThickness, dot: dotOn, color: hex, outline: outlineOn },
      error: "",
      format: FORMAT_VALORANT,
      skipped: skipped
    };
  }

  const Codec = {
    encode: encode,
    decode: decode,
    isProfileCode: isProfileCode,
    DEFAULT_HEX: DEFAULT_HEX
  };

  /* ===================================================================== *
   * Sensitivity math — port of crates/input_cal/src/sensitivity.rs
   * Game rows copied from content/games.toml.
   * ===================================================================== */
  const CM_PER_INCH = 2.54;
  const M_YAW_DEFAULT = 0.022;
  const GAMES = [
    { id: "valorant", name: "VALORANT", yaw: 0.07, unit: "decimal", min: 0.01, max: 5.0, fov: 103.0, confidence: "confirmed" },
    { id: "cs2", name: "Counter-Strike 2", yaw: 0.022, unit: "decimal", min: 0.1, max: 10.0, fov: 106.26, confidence: "confirmed" },
    { id: "fortnite", name: "Fortnite (X-axis %)", yaw: 0.005555, unit: "percent", min: 1.0, max: 100.0, fov: 90.0, confidence: "confirmed" },
    { id: "fortnite_legacy", name: "Fortnite (legacy 0-1 slider)", yaw: 0.5555, unit: "legacy_0_1", min: 0.01, max: 1.0, fov: 90.0, confidence: "confirmed" },
    { id: "apex_legends", name: "Apex Legends", yaw: 0.022, unit: "decimal", min: 0.1, max: 10.0, fov: 110.0, confidence: "community" },
    { id: "overwatch2", name: "Overwatch 2", yaw: 0.0066, unit: "decimal", min: 0.5, max: 100.0, fov: 103.0, confidence: "confirmed" },
    { id: "r6_siege", name: "Rainbow Six Siege", yaw: 0.00572958, unit: "decimal", min: 1.0, max: 100.0, fov: 90.0, confidence: "confirmed" },
    { id: "cod_warzone", name: "Call of Duty / Warzone", yaw: 0.0066, unit: "decimal", min: 1.0, max: 20.0, fov: 100.0, confidence: "community" },
    { id: "marvel_rivals", name: "Marvel Rivals", yaw: 0.0175, unit: "decimal", min: 1.0, max: 20.0, fov: 103.0, confidence: "community" },
    { id: "the_finals", name: "The Finals", yaw: 0.001, unit: "decimal", min: 1.0, max: 100.0, fov: 100.0, confidence: "approximate" },
    { id: "tarkov", name: "Escape from Tarkov", yaw: 0.125, unit: "decimal", min: 0.05, max: 5.0, fov: 75.0, confidence: "approximate" },
    { id: "pubg", name: "PUBG: Battlegrounds", yaw: 0.002222, unit: "decimal", min: 1.0, max: 100.0, fov: 90.0, confidence: "approximate" },
    { id: "halo_infinite", name: "Halo Infinite", yaw: 0.0225, unit: "decimal", min: 0.5, max: 20.0, fov: 104.0, confidence: "approximate" },
    { id: "custom", name: "Custom (m_yaw)", yaw: 0.022, unit: "m_yaw", min: 0.001, max: 0.5, fov: 106.26, confidence: "confirmed" }
  ];

  function sensProfile(game, sens, dpi) {
    const mYaw = game.unit === "m_yaw";
    const base = mYaw ? sens : game.yaw * sens;
    const counts360 = 360 / base;
    const in360 = counts360 / dpi;
    const cm360 = in360 * CM_PER_INCH;
    const edpi = mYaw ? dpi * (sens / M_YAW_DEFAULT) : dpi * sens;
    return { cm360: cm360, in360: in360, counts360: counts360, edpi: edpi };
  }

  function convertSens(from, sens, to) {
    const fromDpc = from.unit === "m_yaw" ? sens : from.yaw * sens;
    return to.unit === "m_yaw" ? fromDpc : fromDpc / to.yaw;
  }

  /* ===================================================================== *
   * UI
   * ===================================================================== */
  const THEMES = ["midnight", "aurora", "ocean", "ember", "forest", "daylight"];
  const PROFILE_EXAMPLE = "0;s;1;P;c;5;h;0;m;1;0l;4;0o;2;0a;1;0f;0;1b;0;S;c;4;o;1";
  const SWATCHES = ["ffb020", "38d3f2", "e8ecf2", "3ddc97", "ff5ac8", "ff5c6c"];

  function $(sel, root) {
    return (root || document).querySelector(sel);
  }

  function $$(sel, root) {
    return Array.prototype.slice.call((root || document).querySelectorAll(sel));
  }

  function prefersReducedMotion() {
    return typeof global.matchMedia === "function" && global.matchMedia("(prefers-reduced-motion: reduce)").matches;
  }

  function trimNum(v, digits) {
    const s = Number(v).toFixed(digits);
    if (s.indexOf(".") === -1) return s;
    return s.replace(/0+$/, "").replace(/\.$/, "");
  }

  function fmtPx(v) {
    return trimNum(v, 1) + " px";
  }

  /* ------------------------------ toasts ------------------------------ */
  function toast(text, kind) {
    const host = $("#toasts");
    if (!host) return;
    const t = document.createElement("div");
    t.className = "toast toast--" + (kind || "info");
    t.textContent = text;
    host.appendChild(t);
    while (host.children.length > 3) host.removeChild(host.firstElementChild);
    global.requestAnimationFrame(function () { t.classList.add("is-in"); });
    global.setTimeout(function () {
      t.classList.remove("is-in");
      global.setTimeout(function () { if (t.parentNode) t.parentNode.removeChild(t); }, 240);
    }, 2400);
  }

  function copyText(text, okMessage) {
    const fallback = function () {
      let ok = false;
      try {
        const ta = document.createElement("textarea");
        ta.value = text;
        ta.setAttribute("readonly", "");
        ta.style.position = "fixed";
        ta.style.top = "0";
        ta.style.opacity = "0";
        document.body.appendChild(ta);
        ta.focus();
        ta.select();
        ok = document.execCommand("copy");
        document.body.removeChild(ta);
      } catch (e) {
        ok = false;
      }
      toast(ok ? okMessage : "Copy was blocked — select the text and copy it manually", ok ? "success" : "warn");
    };
    if (global.navigator && navigator.clipboard && global.isSecureContext) {
      navigator.clipboard.writeText(text).then(function () { toast(okMessage, "success"); }, fallback);
    } else {
      fallback();
    }
  }

  /* ------------------------------ themes ------------------------------ */
  function initTheme() {
    const group = $("#themeChips");
    if (!group) return;
    const chips = $$(".chip", group);
    const indicator = $(".chip-indicator", group);

    function syncIndicator(animate) {
      const active = group.querySelector('.chip[aria-checked="true"]');
      if (!indicator) return;
      if (!active || !active.offsetWidth) {
        indicator.style.opacity = "0";
        return;
      }
      if (!animate) indicator.style.transition = "none";
      indicator.style.opacity = "1";
      indicator.style.width = active.offsetWidth + "px";
      indicator.style.height = active.offsetHeight + "px";
      indicator.style.transform = "translate(" + active.offsetLeft + "px," + active.offsetTop + "px)";
      if (!animate) {
        void indicator.offsetWidth;
        indicator.style.transition = "";
      }
    }

    function apply(theme, persist) {
      if (THEMES.indexOf(theme) === -1) theme = "midnight";
      document.documentElement.setAttribute("data-theme", theme);
      chips.forEach(function (c) { c.setAttribute("aria-checked", String(c.getAttribute("data-theme") === theme)); });
      syncIndicator(true);
      if (persist) {
        try { global.localStorage.setItem("sightline-playground-theme", theme); } catch (e) { /* private mode */ }
      }
    }

    chips.forEach(function (c) {
      c.addEventListener("click", function () { apply(c.getAttribute("data-theme"), true); });
    });
    group.addEventListener("keydown", function (ev) {
      const cur = chips.indexOf(group.querySelector('.chip[aria-checked="true"]'));
      let next = -1;
      if (ev.key === "ArrowRight" || ev.key === "ArrowDown") next = (cur + 1) % chips.length;
      else if (ev.key === "ArrowLeft" || ev.key === "ArrowUp") next = (cur - 1 + chips.length) % chips.length;
      else if (ev.key === "Home") next = 0;
      else if (ev.key === "End") next = chips.length - 1;
      if (next >= 0) {
        ev.preventDefault();
        apply(chips[next].getAttribute("data-theme"), true);
        chips[next].focus();
      }
    });

    let saved = "midnight";
    try { saved = global.localStorage.getItem("sightline-playground-theme") || "midnight"; } catch (e) { /* ignore */ }
    apply(saved, false);
    global.requestAnimationFrame(function () { syncIndicator(false); });
    if (typeof ResizeObserver !== "undefined") {
      new ResizeObserver(function () { syncIndicator(false); }).observe(group);
    }
  }

  /* --------------------------- canvas preview --------------------------- */
  function drawPreview(canvas, cfg, zoom) {
    const host = canvas.parentElement;
    if (!host) return;
    const cssW = host.clientWidth;
    const cssH = host.clientHeight;
    if (!cssW || !cssH) return;
    const dpr = Math.min(global.devicePixelRatio || 1, 2);
    const pxW = Math.round(cssW * dpr);
    const pxH = Math.round(cssH * dpr);
    if (canvas.width !== pxW || canvas.height !== pxH) {
      canvas.width = pxW;
      canvas.height = pxH;
    }
    const ctx = canvas.getContext("2d");
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.fillStyle = "#0a0c10";
    ctx.fillRect(0, 0, cssW, cssH);

    const midX = cssW / 2;
    const midY = cssH / 2;
    ctx.strokeStyle = "rgba(255,255,255,0.07)";
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(0, Math.round(midY) + 0.5);
    ctx.lineTo(cssW, Math.round(midY) + 0.5);
    ctx.moveTo(Math.round(midX) + 0.5, 0);
    ctx.lineTo(Math.round(midX) + 0.5, cssH);
    ctx.stroke();

    if (!cfg) return;

    /* Mirrors OTLCrosshairPreview._draw(): 3 px outline allowance, dot radius = max(t * 0.75, 2.5). */
    const lineLen = Math.max(0, cfg.length) * zoom;
    const gap = Math.max(0, cfg.gap) * zoom;
    const thickness = Math.max(1, cfg.thickness) * zoom;
    const color = "#" + cfg.color;
    const outlineColor = "#05070a";
    const dirs = [[0, -1], [0, 1], [-1, 0], [1, 0]];
    ctx.lineCap = "butt";

    if (cfg.outline) {
      ctx.strokeStyle = outlineColor;
      ctx.lineWidth = thickness + 3;
      if (lineLen > 0.01) {
        dirs.forEach(function (d) {
          ctx.beginPath();
          ctx.moveTo(midX + d[0] * gap, midY + d[1] * gap);
          ctx.lineTo(midX + d[0] * (gap + lineLen), midY + d[1] * (gap + lineLen));
          ctx.stroke();
        });
      }
    }
    ctx.strokeStyle = color;
    ctx.lineWidth = thickness;
    if (lineLen > 0.01) {
      dirs.forEach(function (d) {
        ctx.beginPath();
        ctx.moveTo(midX + d[0] * gap, midY + d[1] * gap);
        ctx.lineTo(midX + d[0] * (gap + lineLen), midY + d[1] * (gap + lineLen));
        ctx.stroke();
      });
    }
    if (cfg.dot) {
      const dotRadius = Math.max(thickness * 0.75, 2.5);
      if (cfg.outline) {
        ctx.fillStyle = outlineColor;
        ctx.beginPath();
        ctx.arc(midX, midY, dotRadius + 2, 0, Math.PI * 2);
        ctx.fill();
      }
      ctx.fillStyle = color;
      ctx.beginPath();
      ctx.arc(midX, midY, dotRadius, 0, Math.PI * 2);
      ctx.fill();
    }
  }

  /* ------------------------------ decoder ------------------------------ */
  function initDecoder() {
    const codeInput = $("#codeInput");
    const decodeBtn = $("#decodeBtn");
    const presets = $("#codePresets");
    const statusEl = $("#decodeStatus");
    const errorEl = $("#decodeError");
    const resultEl = $("#decodeResult");
    const emptyEl = $("#decodeEmpty");
    const captionEl = $("#decodeCaption");
    const canvas = $("#decodeCanvas");
    const zoomSlider = $("#zoomSlider");
    const zoomBadge = $("#zoomBadge");
    const dLength = $("#dLength");
    const dGap = $("#dGap");
    const dThickness = $("#dThickness");
    const dDot = $("#dDot");
    const dOutline = $("#dOutline");
    const dColorText = $("#dColorText");
    const dColorSwatch = $("#dColorSwatch");
    const dSkippedWrap = $("#dSkippedWrap");
    const dSkipped = $("#dSkipped");
    const dNote = $("#dNote");
    const state = { decoded: null, zoom: 3 };

    function zoomLabel() {
      return trimNum(state.zoom, 1);
    }

    function updateFill() {
      const min = parseFloat(zoomSlider.min);
      const max = parseFloat(zoomSlider.max);
      const pct = ((state.zoom - min) / (max - min)) * 100;
      zoomSlider.style.setProperty("--fill", pct + "%");
      zoomBadge.textContent = zoomLabel() + "×";
    }

    function paint() {
      const res = state.decoded;
      const ok = Boolean(res && res.ok);
      drawPreview(canvas, ok ? res.cfg : null, state.zoom);
      emptyEl.hidden = ok;
      if (!ok) {
        emptyEl.textContent = res && res.error ? "No reticle to preview" : "Paste a code to see the reticle";
        captionEl.textContent = zoomLabel() + "× zoom — waiting for a valid crosshair";
        return;
      }
      const c = res.cfg;
      captionEl.textContent = (res.format === "valorant" ? "Profile code" : "Sightline share code") +
        " · " + zoomLabel() + "× zoom · " + trimNum(c.length, 1) + " / " + trimNum(c.gap, 1) + " / " +
        trimNum(c.thickness, 1) + " px · #" + c.color;
    }

    function setStatus(kind, text) {
      statusEl.className = "pill " + kind;
      statusEl.textContent = text;
    }

    function runDecode() {
      const res = Codec.decode(codeInput.value);
      state.decoded = res;
      if (!res.ok) {
        setStatus("pill--bad", "Couldn't read that code");
        errorEl.textContent = res.error;
        errorEl.hidden = false;
        resultEl.hidden = true;
        dSkippedWrap.hidden = true;
        dSkipped.textContent = "";
        dNote.textContent = "";
        paint();
        return;
      }
      setStatus(res.format === "valorant" ? "pill--info" : "pill--ok",
        res.format === "valorant" ? "Profile code recognised" : "Sightline share code");
      errorEl.hidden = true;
      resultEl.hidden = false;
      const c = res.cfg;
      dLength.textContent = fmtPx(c.length);
      dGap.textContent = fmtPx(c.gap);
      dThickness.textContent = fmtPx(c.thickness);
      dDot.textContent = c.dot ? "On" : "Off";
      dOutline.textContent = c.outline ? "On" : "Off";
      dColorText.textContent = "#" + c.color;
      dColorSwatch.style.background = "#" + c.color;

      dSkipped.textContent = "";
      if (res.skipped.length) {
        dSkippedWrap.hidden = false;
        res.skipped.forEach(function (s) {
          const chip = document.createElement("li");
          chip.className = "skip-chip";
          chip.textContent = s;
          dSkipped.appendChild(chip);
        });
        dNote.textContent = "Mapped from the primary reticle. Sightline parses this text only; it never reads or touches a game.";
      } else {
        dSkippedWrap.hidden = true;
        dNote.textContent = res.format === "valorant"
          ? "Every feature in this code maps onto a Sightline crosshair setting. Plain-text parsing only."
          : "Integrity check passed (first 4 hex digits of the payload's SHA-256).";
      }
      paint();
    }

    decodeBtn.addEventListener("click", runDecode);
    codeInput.addEventListener("keydown", function (ev) {
      if (ev.key === "Enter" && !ev.shiftKey) {
        ev.preventDefault();
        runDecode();
      }
    });
    presets.addEventListener("click", function (ev) {
      const btn = ev.target.closest("[data-code]");
      if (!btn) return;
      codeInput.value = btn.getAttribute("data-code");
      runDecode();
    });
    zoomSlider.addEventListener("input", function () {
      state.zoom = parseFloat(zoomSlider.value) || 3;
      updateFill();
      paint();
    });

    codeInput.value = PROFILE_EXAMPLE;
    zoomSlider.value = String(state.zoom);
    updateFill();
    runDecode();

    global.SightlinePlaygroundUI = global.SightlinePlaygroundUI || {};
    global.SightlinePlaygroundUI.paintDecoder = paint;
  }

  /* ------------------------------ builder ------------------------------ */
  function initBuilder() {
    const canvas = $("#buildCanvas");
    const codeEl = $("#builderCode");
    const captionEl = $("#builderCaption");
    const dotBtn = $("#bDot");
    const outlineBtn = $("#bOutline");
    const customColor = $("#bCustomColor");
    const swatches = $$("[data-color]", $("#bColors"));
    const builder = { length: 6, gap: 3, thickness: 2, dot: true, outline: true, color: "ffb020" };

    const sliders = {
      length: { input: $("#bLength"), badge: $("#bLengthBadge"), label: "Length" },
      gap: { input: $("#bGap"), badge: $("#bGapBadge"), label: "Gap" },
      thickness: { input: $("#bThickness"), badge: $("#bThicknessBadge"), label: "Thickness" }
    };

    function updateRange(input) {
      const min = parseFloat(input.min);
      const max = parseFloat(input.max);
      const v = parseFloat(input.value);
      input.style.setProperty("--fill", (((v - min) / (max - min)) * 100) + "%");
    }

    function syncSwatches() {
      swatches.forEach(function (b) {
        const on = b.getAttribute("data-color").toLowerCase() === builder.color;
        b.setAttribute("aria-pressed", String(on));
      });
      if (customColor && /^[0-9a-f]{6}$/.test(builder.color)) customColor.value = "#" + builder.color;
    }

    function render() {
      const res = Codec.decode(Codec.encode(builder));
      const canon = res.ok ? res.cfg : builder;
      drawPreview(canvas, canon, 2.5);
      codeEl.textContent = Codec.encode(canon);
      captionEl.textContent = "2.5× zoom · " + trimNum(canon.length, 1) + " / " + trimNum(canon.gap, 1) + " / " +
        trimNum(canon.thickness, 1) + " px · dot " + (canon.dot ? "on" : "off") + " · outline " +
        (canon.outline ? "on" : "off") + " · #" + canon.color;
      Object.keys(sliders).forEach(function (key) {
        const s = sliders[key];
        s.input.value = String(builder[key]);
        updateRange(s.input);
        if (!s.badge.querySelector("input")) s.badge.textContent = fmtPx(builder[key]);
      });
      dotBtn.setAttribute("aria-checked", String(builder.dot));
      outlineBtn.setAttribute("aria-checked", String(builder.outline));
      syncSwatches();
    }

    function openExact(key) {
      const s = sliders[key];
      const badge = s.badge;
      if (badge.querySelector("input")) return;
      const slider = s.input;
      const edit = document.createElement("input");
      edit.type = "number";
      edit.className = "value-edit";
      edit.min = slider.min;
      edit.max = slider.max;
      edit.step = slider.step;
      edit.value = String(builder[key]);
      edit.setAttribute("aria-label", s.label + " exact value");
      badge.textContent = "";
      badge.appendChild(edit);
      edit.focus();
      edit.select();
      let done = false;
      function commit(accept) {
        if (done) return;
        done = true;
        if (accept) {
          const v = parseFloat(edit.value);
          if (Number.isFinite(v)) {
            const lo = parseFloat(slider.min);
            const hi = parseFloat(slider.max);
            const step = parseFloat(slider.step);
            builder[key] = clamp(Math.round(clamp(v, lo, hi) / step) * step, lo, hi);
          }
        }
        badge.textContent = fmtPx(builder[key]);
        render();
      }
      edit.addEventListener("keydown", function (ev) {
        if (ev.key === "Enter") { ev.preventDefault(); commit(true); }
        else if (ev.key === "Escape") { ev.preventDefault(); commit(false); }
      });
      edit.addEventListener("blur", function () { commit(true); });
    }

    Object.keys(sliders).forEach(function (key) {
      const s = sliders[key];
      s.input.addEventListener("input", function () {
        builder[key] = parseFloat(s.input.value);
        render();
      });
      s.badge.addEventListener("click", function () { openExact(key); });
      s.badge.addEventListener("keydown", function (ev) {
        if (ev.target !== s.badge) return;
        if (ev.key === "Enter" || ev.key === " ") {
          ev.preventDefault();
          openExact(key);
        }
      });
    });

    function wireSwitch(btn, key) {
      btn.addEventListener("click", function () {
        builder[key] = !builder[key];
        render();
      });
    }
    wireSwitch(dotBtn, "dot");
    wireSwitch(outlineBtn, "outline");

    swatches.forEach(function (b) {
      b.addEventListener("click", function () {
        builder.color = b.getAttribute("data-color").toLowerCase();
        render();
      });
    });
    if (customColor) {
      customColor.addEventListener("input", function () {
        const hex = customColor.value.replace(/^#/, "").toLowerCase();
        if (/^[0-9a-f]{6}$/.test(hex)) {
          builder.color = hex;
          render();
        }
      });
    }

    $("#copyBuilderBtn").addEventListener("click", function () {
      copyText(codeEl.textContent, "Share code copied");
    });
    $("#openBuilderBtn").addEventListener("click", function () {
      const codeInput = $("#codeInput");
      codeInput.value = codeEl.textContent;
      $("#decodeBtn").click();
      const card = $("#decodeCard");
      if (card && card.scrollIntoView) {
        card.scrollIntoView({ behavior: prefersReducedMotion() ? "auto" : "smooth", block: "start" });
      }
      $("#codeInput").focus({ preventScroll: true });
      $("#codeInput").select();
    });

    render();
    global.SightlinePlaygroundUI = global.SightlinePlaygroundUI || {};
    global.SightlinePlaygroundUI.paintBuilder = render;
  }

  /* ---------------------------- sensitivity ---------------------------- */
  function initSens() {
    const fromSel = $("#fromGame");
    const toSel = $("#toGame");
    const dpiInput = $("#dpiInput");
    const sensInput = $("#sensInput");
    const unitHint = $("#sensUnitHint");
    const fromNote = $("#fromNote");
    const outCm = $("#outCm");
    const outSub = $("#outSub");
    const outConv = $("#outConv");
    const outConvGame = $("#outConvGame");
    const convConfidence = $("#convConfidence");
    const sensNote = $("#sensNote");
    let convText = "";

    GAMES.forEach(function (g) {
      [fromSel, toSel].forEach(function (sel) {
        const opt = document.createElement("option");
        opt.value = g.id;
        opt.textContent = g.name;
        sel.appendChild(opt);
      });
    });
    fromSel.value = "valorant";
    toSel.value = "cs2";
    dpiInput.value = "800";
    sensInput.value = "0.4";

    function gameById(id) {
      for (let i = 0; i < GAMES.length; i++) if (GAMES[i].id === id) return GAMES[i];
      return GAMES[0];
    }

    function unitText(g) {
      switch (g.unit) {
        case "percent": return "X-axis percent (" + g.min + "–" + g.max + ")";
        case "legacy_0_1": return "legacy 0–1 slider (" + g.min + "–" + g.max + ")";
        case "m_yaw": return "m_yaw in degrees per count (" + g.min + "–" + g.max + ")";
        default: return "decimal sensitivity (" + g.min + "–" + g.max + ")";
      }
    }

    function fmtEdpi(v) {
      return trimNum(v, 2);
    }

    function render() {
      const from = gameById(fromSel.value);
      const to = gameById(toSel.value);
      const dpi = parseFloat(dpiInput.value);
      const sens = parseFloat(sensInput.value);
      unitHint.textContent = from.name + " uses " + unitText(from) + ".";
      fromNote.textContent = from.unit === "m_yaw"
        ? "Custom yaw: the number you type is already the degrees-per-count value (default m_yaw is 0.022)."
        : "yaw " + from.yaw + "° per count at sensitivity 1 · provenance: " + from.confidence + " · editable in content/games.toml";
      if (!(Number.isFinite(dpi) && dpi > 0 && Number.isFinite(sens) && sens > 0)) {
        outCm.textContent = "—";
        outSub.textContent = "Type a DPI and a sensitivity above zero.";
        outConv.textContent = "—";
        outConvGame.textContent = to.name;
        convConfidence.textContent = to.confidence;
        convConfidence.className = "pill pill--muted";
        sensNote.textContent = "";
        convText = "";
        return;
      }
      const p = sensProfile(from, sens, dpi);
      outCm.textContent = p.cm360.toFixed(2);
      outSub.textContent = p.in360.toFixed(2) + " in per 360° · " + fmtEdpi(p.edpi) + " eDPI · " +
        Math.round(p.counts360).toLocaleString("en-US") + " raw counts";
      const conv = convertSens(from, sens, to);
      convText = trimNum(conv, 4);
      outConv.textContent = convText;
      outConvGame.textContent = to.name;
      convConfidence.textContent = to.confidence;
      convConfidence.className = "pill pill--" +
        (to.confidence === "confirmed" ? "ok" : to.confidence === "community" ? "info" : "warn");
      if (from.id === to.id) {
        sensNote.textContent = "Same game on both ends — the converted value equals your input.";
      } else if (to.unit === "m_yaw") {
        sensNote.textContent = "The target is an m_yaw value in degrees per count; enter it in the game's m_yaw setting.";
      } else if (to.unit === "percent") {
        sensNote.textContent = "The target value is the game's X-axis percentage.";
      } else if (to.unit === "legacy_0_1") {
        sensNote.textContent = "The target value is the game's legacy 0–1 slider.";
      } else {
        sensNote.textContent = "Hipfire values: both inputs now turn the same number of degrees per raw mouse count.";
      }
    }

    [fromSel, toSel].forEach(function (s) { s.addEventListener("change", render); });
    [dpiInput, sensInput].forEach(function (i) { i.addEventListener("input", render); });

    $("#swapBtn").addEventListener("click", function () {
      const from = gameById(fromSel.value);
      const to = gameById(toSel.value);
      const sens = parseFloat(sensInput.value);
      let conv = NaN;
      if (Number.isFinite(sens) && sens > 0) conv = convertSens(from, sens, to);
      fromSel.value = to.id;
      toSel.value = from.id;
      if (Number.isFinite(conv) && conv > 0) sensInput.value = trimNum(conv, 4);
      render();
      toast("Swapped ends", "info");
    });
    $("#copyConvBtn").addEventListener("click", function () {
      if (!convText) {
        toast("Enter a DPI and a sensitivity above zero first", "warn");
        return;
      }
      copyText(convText, "Converted sensitivity copied");
    });

    render();
  }

  /* ------------------------------ resize ------------------------------ */
  function initResize() {
    if (typeof ResizeObserver === "undefined") {
      global.addEventListener("resize", function () {
        const ui = global.SightlinePlaygroundUI || {};
        if (ui.paintDecoder) ui.paintDecoder();
        if (ui.paintBuilder) ui.paintBuilder();
      });
      return;
    }
    const ro = new ResizeObserver(function () {
      const ui = global.SightlinePlaygroundUI || {};
      if (ui.paintDecoder) ui.paintDecoder();
      if (ui.paintBuilder) ui.paintBuilder();
    });
    const dStage = $("#decodeStage");
    const bStage = $("#buildStage");
    if (dStage) ro.observe(dStage);
    if (bStage) ro.observe(bStage);
  }

  function init() {
    initTheme();
    initDecoder();
    initBuilder();
    initSens();
    initResize();
  }

  /* Public surface (Node tests use Codec / GAMES / sensProfile / convertSens). */
  global.SightlinePlayground = {
    Codec: Codec,
    GAMES: GAMES,
    sensProfile: sensProfile,
    convertSens: convertSens,
    sha256Hex: sha256Hex
  };
  if (typeof module !== "undefined" && module.exports) module.exports = global.SightlinePlayground;
  if (typeof document !== "undefined") {
    if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", init);
    else init();
  }
})(typeof window !== "undefined" ? window : globalThis);