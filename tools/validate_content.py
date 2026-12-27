#!/usr/bin/env python3
"""Validate the Open Tactical Lab content tree (games.toml, weapons.toml, drills/*.toml).

Usage:
    python tools/validate_content.py [content_dir]

``content_dir`` defaults to ``<repo>/content``. Prints one PASS/FAIL line per check
and a final SUMMARY line; exits 1 when anything fails. Standard library only
(``tomllib`` requires Python 3.11+).
"""

from __future__ import annotations

import re
import sys
import tomllib
from pathlib import Path
from typing import Any

# ---------------------------------------------------------------------------
# Expected data (content/schemas/*.schema.md)
# ---------------------------------------------------------------------------

REQUIRED_GAME_IDS = [
    "valorant", "cs2", "fortnite", "fortnite_legacy", "apex_legends", "overwatch2",
    "r6_siege", "cod_warzone", "marvel_rivals", "the_finals", "tarkov", "pubg",
    "halo_infinite", "custom",
]
MIN_GAMES = 13
YAW_CONFIDENCE = {"confirmed", "community", "approximate"}
SENS_UNITS = {"decimal", "percent", "legacy_0_1", "m_yaw"}
GAME_FAMILIES = {"tac_fps", "hero_arena", "battle_royale", "extraction"}
EXPORT_PLACEHOLDERS = {"sens", "ads_mult", "dpi", "yaw", "fov"}
PLACEHOLDER_RE = re.compile(r"\{([^{}]*)\}")

REQUIRED_WEAPON_IDS = [
    "ar_standard", "smg_rush", "dmr_precision", "sniper_bolt", "lmg_suppress",
    "pistol_service", "long_range_tap_rifle",
]
FIRE_MODES = {"auto", "burst", "single", "bolt"}
RECOIL_KEYS = [
    "per_shot_pitch_deg", "per_shot_yaw_deg", "max_shots", "pattern_seed",
    "yaw_frequency", "reset_delay_s", "reset_speed",
]
WEAPON_REQUIRED_FIELDS = [
    "id", "name", "class", "fire_mode", "rpm", "damage", "headshot_multiplier",
    "magazine", "reserve", "reload_s",
]

ARCHETYPES = {
    1: "static_grid_acquisition",
    2: "micro_flick_head_line",
    3: "smooth_linear_tracking",
    4: "reactive_strafe_tracking",
    5: "multi_target_switching",
    6: "angle_hold_reaction",
    7: "pre_aim_pathing",
    8: "peek_cover_discipline",
    9: "spatial_audio_to_angle",
    10: "outnumbered_isolation",
    11: "utility_flash_turn_react",
    12: "rapid_cover_build_edit",
    13: "camera_offset_peek_advantage",
    14: "close_quarters_burst_confirm",
    15: "verticality_high_ground_retake",
    16: "zone_third_party_rotation",
    17: "velocity_gate_counter_strafe",
    18: "recoil_trace",
    19: "moving_target_projectile_lead",
    20: "cold_start_diagnostic_gauntlet",
    21: "long_range_tap_reset",
    22: "multi_angle_site_clear",
    23: "pistol_round_eco_spam",
    24: "bolt_sniper_flick_rezoom",
    25: "smoked_choke_spam_audio_confirm",
    26: "anti_trade_multi_peek_timing",
    27: "jiggle_peek_info_one_tap_punish",
    28: "live_dynamic_recoil_burst_transfer",
    29: "close_quarters_pellet_snap",
    30: "tight_angle_ambush_punish",
    31: "multi_entry_choke_hold",
    32: "vertical_drop_shotgun_duel",
}
DRILL_GAMES = {"valorant", "cs2"}
DIFFICULTIES = {"warmup", "competitive", "pro"}
AXES = {
    "accuracy", "reaction", "tracking", "precision", "switching",
    "angle_clearing", "counter_strafe", "recoil_reset", "tap_cadence", "movement",
}
MAPS = {"tac_site_a", "long_lane_arena", "cqb_duel_box", "vertical_arena"}
PRESETS = ["tac_fps", "hero_arena", "battle_royale", "extraction"]
DRILL_FILE_RE = re.compile(r"^(\d{2})_([a-z0-9_]+)\.toml$")
SNAKE_RE = re.compile(r"^[a-z][a-z0-9_]*$")
RECOIL_MODELS = {"legacy", "fixed_pattern", "seeded_sway"}
SWAY_KEYS = ["seed", "climb_pitch", "climb_shots", "sustain_pitch", "sway_yaw", "sway_frequency", "flip_after_shots", "flip_jitter", "shots"]
ADS_KEYS = ["zoom", "fire_rate_multiplier", "recoil_multiplier", "spread_multiplier"]
EXPECTED_DRILLS = 32


def is_number(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def is_nonempty_str(value: Any) -> bool:
    return isinstance(value, str) and value.strip() != ""


class Checker:
    def __init__(self) -> None:
        self.passed = 0
        self.failed = 0
        self.failures: list[str] = []

    def ok(self, message: str) -> None:
        self.passed += 1
        print(f"PASS {message}")

    def bad(self, message: str) -> None:
        self.failed += 1
        self.failures.append(message)
        print(f"FAIL {message}")

    def check(self, condition: bool, ok_message: str, fail_message: str) -> bool:
        if condition:
            self.ok(ok_message)
        else:
            self.bad(fail_message)
        return condition


def load_toml(path: Path, checker: Checker, label: str) -> dict[str, Any] | None:
    if not path.is_file():
        checker.bad(f"{label}: file not found ({path})")
        return None
    try:
        with path.open("rb") as fh:
            data = tomllib.load(fh)
    except (tomllib.TOMLDecodeError, OSError) as exc:
        checker.bad(f"{label}: TOML parse error: {exc}")
        return None
    if not isinstance(data, dict):
        checker.bad(f"{label}: top level is not a table")
        return None
    return data


# ---------------------------------------------------------------------------
# games.toml
# ---------------------------------------------------------------------------

def validate_games(content_dir: Path, checker: Checker) -> None:
    label = "games.toml"
    data = load_toml(content_dir / "games.toml", checker, label)
    if data is None:
        return

    checker.check(
        data.get("schema_version") == 1,
        f"{label}: schema_version = 1",
        f"{label}: schema_version is {data.get('schema_version')!r}, expected 1",
    )
    games = data.get("games")
    if not isinstance(games, list) or not games:
        checker.bad(f"{label}: 'games' array is missing or empty")
        return

    ids = [g.get("id") for g in games if isinstance(g, dict)]
    missing = [gid for gid in REQUIRED_GAME_IDS if gid not in ids]
    checker.check(
        len(games) >= MIN_GAMES and not missing,
        f"{label}: {len(games)} game rows (>= {MIN_GAMES}), all {len(REQUIRED_GAME_IDS)} required ids present",
        f"{label}: expected >= {MIN_GAMES} games containing all required ids; got {len(games)} rows, missing ids: {missing}",
    )
    duplicates = sorted({gid for gid in ids if ids.count(gid) > 1})
    checker.check(
        not duplicates,
        f"{label}: game ids are unique",
        f"{label}: duplicate game ids: {duplicates}",
    )

    problems: list[str] = []
    for index, game in enumerate(games):
        who = f"games[{index}]"
        if not isinstance(game, dict):
            problems.append(f"{who}: entry is not a table")
            continue
        gid = game.get("id")
        if is_nonempty_str(gid):
            who = f"games[{index}] '{gid}'"
        else:
            problems.append(f"{who}: missing/empty id")
        for field in ("name", "family", "sens_unit"):
            if not is_nonempty_str(game.get(field)):
                problems.append(f"{who}: missing/empty '{field}'")
        if game.get("family") not in GAME_FAMILIES:
            problems.append(f"{who}: family {game.get('family')!r} not in {sorted(GAME_FAMILIES)}")
        if game.get("sens_unit") not in SENS_UNITS:
            problems.append(f"{who}: sens_unit {game.get('sens_unit')!r} not in {sorted(SENS_UNITS)}")
        yaw = game.get("yaw_deg")
        if not (is_number(yaw) and yaw > 0):
            problems.append(f"{who}: yaw_deg must be > 0, got {yaw!r}")
        if game.get("yaw_confidence") not in YAW_CONFIDENCE:
            problems.append(f"{who}: yaw_confidence {game.get('yaw_confidence')!r} not in {sorted(YAW_CONFIDENCE)}")
        if not is_nonempty_str(game.get("source_note")):
            problems.append(f"{who}: source_note must be a non-empty string")
        hfov = game.get("hip_hfov_deg")
        if not (is_number(hfov) and 1.0 < hfov < 180.0):
            problems.append(f"{who}: hip_hfov_deg must be between 1 and 180, got {hfov!r}")

        # Sensitivity range: sens_min must be positive and strictly below sens_max.
        # (The brief's "1 <= sens_min" is read as "sens_min > 0": the tuned rows use
        # fractional minimums such as Valorant 0.01, CS2 0.1 and custom m_yaw 0.001.)
        lo, hi = game.get("sens_min"), game.get("sens_max")
        if not (is_number(lo) and is_number(hi) and 0 < lo < hi):
            problems.append(f"{who}: require 0 < sens_min < sens_max, got sens_min={lo!r} sens_max={hi!r}")

        # Export template.
        export = game.get("export")
        if not isinstance(export, dict):
            problems.append(f"{who}: missing [games.export] table")
        else:
            if not is_nonempty_str(export.get("label")):
                problems.append(f"{who}: export.label must be non-empty")
            template = export.get("template")
            if not isinstance(template, str) or template == "":
                problems.append(f"{who}: export.template must be a non-empty string")
            else:
                used = set(PLACEHOLDER_RE.findall(template))
                unknown = sorted(used - EXPORT_PLACEHOLDERS)
                if unknown:
                    problems.append(f"{who}: export.template has unknown placeholder(s) {unknown}")

        # Scopes: non-empty, first is hip with zoom 1.0, zooms strictly ascending.
        scopes = game.get("scopes")
        if not isinstance(scopes, list) or not scopes:
            problems.append(f"{who}: scopes must be a non-empty array")
        else:
            prev_zoom: float | None = None
            for s_index, scope in enumerate(scopes):
                if not isinstance(scope, dict):
                    problems.append(f"{who}: scopes[{s_index}] is not a table")
                    prev_zoom = None
                    continue
                sid, slab, zoom = scope.get("id"), scope.get("label"), scope.get("zoom")
                if not is_nonempty_str(sid) or not is_nonempty_str(slab):
                    problems.append(f"{who}: scopes[{s_index}] needs non-empty id and label")
                if not (is_number(zoom) and zoom > 0):
                    problems.append(f"{who}: scopes[{s_index}] zoom must be > 0, got {zoom!r}")
                    prev_zoom = None
                    continue
                if s_index == 0:
                    if sid != "hip" or not (is_number(zoom) and abs(float(zoom) - 1.0) < 1e-9):
                        problems.append(f"{who}: first scope must be id 'hip' with zoom 1.0 (got {sid!r}, {zoom!r})")
                if prev_zoom is not None and not float(zoom) > prev_zoom:
                    problems.append(f"{who}: scope zooms must be strictly ascending ({prev_zoom} then {zoom})")
                prev_zoom = float(zoom)

    if problems:
        for problem in problems:
            checker.bad(f"{label}: {problem}")
    else:
        checker.ok(f"{label}: all rows have provenance, export placeholders, hip-first ascending scopes and valid sens ranges")


# ---------------------------------------------------------------------------
# weapons.toml
# ---------------------------------------------------------------------------


def validate_weapon_v2(who: str, weapon: dict[str, Any], problems: list[str], archetypes_seen: dict[str, str]) -> None:
    """Schema-2 checks mirroring crates/sim_core/src/weapons.rs validation."""
    wid = str(weapon.get("id"))
    arch = weapon.get("archetype")
    if not (is_nonempty_str(arch) and SNAKE_RE.match(arch)):
        problems.append(f"{who}: archetype must be non-empty snake_case, got {arch!r}")
    elif arch in archetypes_seen:
        problems.append(f"{who}: duplicate archetype '{arch}' (also {archetypes_seen[arch]})")
    else:
        archetypes_seen[arch] = wid
    gref = weapon.get("game_ref", "")
    if not isinstance(gref, str) or (gref != "" and not SNAKE_RE.match(gref)):
        problems.append(f"{who}: game_ref must be empty or snake_case, got {gref!r}")
    model = weapon.get("recoil_model", "legacy")
    if model not in RECOIL_MODELS:
        problems.append(f"{who}: recoil_model {model!r} not in {sorted(RECOIL_MODELS)}")
    for key in ("recoil_scale", "crouching_spread_multiplier"):
        if key in weapon and not (is_number(weapon[key]) and weapon[key] > 0):
            problems.append(f"{who}: {key} must be > 0, got {weapon[key]!r}")
    recoil = weapon.get("recoil") if isinstance(weapon.get("recoil"), dict) else {}
    max_shots = recoil.get("max_shots")
    if model == "fixed_pattern":
        spray = weapon.get("spray")
        if not isinstance(spray, list) or not spray:
            problems.append(f"{who}: fixed_pattern requires a non-empty spray array")
        else:
            bad = [i for i, row in enumerate(spray)
                   if not (isinstance(row, list) and len(row) == 2 and all(is_number(v) for v in row))]
            if bad:
                problems.append(f"{who}: spray rows must be [yaw, pitch] pairs; bad rows {bad[:5]}")
            else:
                if any(row[1] < 0 for row in spray):
                    problems.append(f"{who}: spray pitch must be >= 0")
                if is_number(max_shots) and int(max_shots) != len(spray):
                    problems.append(f"{who}: recoil.max_shots {max_shots} != len(spray) {len(spray)}")
    elif model == "seeded_sway":
        sway = weapon.get("sway")
        if not isinstance(sway, dict):
            problems.append(f"{who}: seeded_sway requires [weapons.sway]")
        else:
            miss = [k for k in SWAY_KEYS if k not in sway]
            if miss:
                problems.append(f"{who}: sway missing keys {miss}")
            else:
                for k in SWAY_KEYS:
                    if not is_number(sway[k]):
                        problems.append(f"{who}: sway.{k} must be numeric")
                for k in ("shots", "flip_after_shots", "climb_shots"):
                    if is_number(sway.get(k)) and sway[k] <= 0:
                        problems.append(f"{who}: sway.{k} must be > 0")
                for k in ("climb_pitch", "sustain_pitch", "sway_yaw", "sway_frequency", "flip_jitter"):
                    if is_number(sway.get(k)) and sway[k] < 0:
                        problems.append(f"{who}: sway.{k} must be >= 0")
                if is_number(max_shots) and is_number(sway.get("shots")) and int(max_shots) != int(sway["shots"]):
                    problems.append(f"{who}: recoil.max_shots {max_shots} != sway.shots {sway['shots']}")
    if model != "legacy":
        ads = weapon.get("ads")
        if not isinstance(ads, dict):
            problems.append(f"{who}: missing [weapons.ads] table")
        else:
            for k in ADS_KEYS:
                if not (is_number(ads.get(k)) and ads[k] > 0):
                    problems.append(f"{who}: ads.{k} must be > 0, got {ads.get(k)!r}")
    fo = weapon.get("falloff")
    if fo is not None:
        if not isinstance(fo, dict):
            problems.append(f"{who}: falloff must be a table")
        else:
            s, e, m = fo.get("start_m"), fo.get("end_m"), fo.get("min_multiplier")
            if not (is_number(s) and is_number(e) and 0 <= s < e):
                problems.append(f"{who}: falloff requires 0 <= start_m < end_m, got {s!r}..{e!r}")
            if not (is_number(m) and 0 < m <= 1):
                problems.append(f"{who}: falloff.min_multiplier must be in (0, 1], got {m!r}")
    pe = weapon.get("pellets")
    if pe is not None:
        if not isinstance(pe, dict):
            problems.append(f"{who}: pellets must be a table")
        else:
            c = pe.get("count")
            if not (isinstance(c, int) and not isinstance(c, bool) and 1 <= c <= 32):
                problems.append(f"{who}: pellets.count must be an int in 1..=32, got {c!r}")
            if not (is_number(pe.get("cone_deg")) and pe["cone_deg"] >= 0):
                problems.append(f"{who}: pellets.cone_deg must be >= 0")
            if "center_bias" in pe and not (is_number(pe["center_bias"]) and 0 <= pe["center_bias"] <= 2):
                problems.append(f"{who}: pellets.center_bias must be in 0..=2")
            for k in ("headshot_multiplier", "damage_multiplier"):
                if k in pe and not (is_number(pe[k]) and pe[k] > 0):
                    problems.append(f"{who}: pellets.{k} must be > 0")
    af = weapon.get("alt_fire")
    if af is not None:
        if not isinstance(af, dict):
            problems.append(f"{who}: alt_fire must be a table")
        else:
            kind = af.get("kind")
            if kind not in ("blast", "burst"):
                problems.append(f"{who}: alt_fire.kind {kind!r} must be 'blast' or 'burst'")
            allowed = {"kind", "pellets", "cone_deg", "damage_multiplier"}
            allowed |= {"center_bias"} if kind == "blast" else {"rounds", "interval_s"}
            extra = sorted(set(af) - allowed)
            if extra:
                problems.append(f"{who}: alt_fire has unknown keys {extra} for kind {kind!r}")
            c = af.get("pellets")
            if not (isinstance(c, int) and not isinstance(c, bool) and 1 <= c <= 32):
                problems.append(f"{who}: alt_fire.pellets must be an int in 1..=32, got {c!r}")
            if not (is_number(af.get("cone_deg")) and af["cone_deg"] >= 0):
                problems.append(f"{who}: alt_fire.cone_deg must be >= 0")
            if not (is_number(af.get("damage_multiplier")) and af["damage_multiplier"] > 0):
                problems.append(f"{who}: alt_fire.damage_multiplier must be > 0")
            if kind == "blast":
                cb = af.get("center_bias", 0.0)
                if not (is_number(cb) and 0 <= cb <= 2):
                    problems.append(f"{who}: alt_fire.center_bias must be in 0..=2")
            if kind == "burst":
                r = af.get("rounds")
                if not (isinstance(r, int) and not isinstance(r, bool) and 1 <= r <= 8):
                    problems.append(f"{who}: alt_fire.rounds must be an int in 1..=8, got {r!r}")
                iv = af.get("interval_s", 0.0)
                if not (is_number(iv) and iv >= 0):
                    problems.append(f"{who}: alt_fire.interval_s must be >= 0")
    rr = weapon.get("rpm_ramp")
    if rr is not None:
        if not isinstance(rr, dict):
            problems.append(f"{who}: rpm_ramp must be a table")
        else:
            for k in ("start_rpm", "end_rpm"):
                if not (is_number(rr.get(k)) and rr[k] > 0):
                    problems.append(f"{who}: rpm_ramp.{k} must be > 0")
            rs = rr.get("ramp_shots")
            if not (isinstance(rs, int) and not isinstance(rs, bool) and rs >= 1):
                problems.append(f"{who}: rpm_ramp.ramp_shots must be an int >= 1")


def validate_weapons(content_dir: Path, checker: Checker) -> list[str]:
    """Returns the list of weapon ids (possibly empty when the file is broken)."""
    label = "weapons.toml"
    data = load_toml(content_dir / "weapons.toml", checker, label)
    if data is None:
        return []

    schema_version = data.get("schema_version")
    checker.check(
        schema_version in (1, 2),
        f"{label}: schema_version in (1, 2) (got {schema_version!r})",
        f"{label}: schema_version is {schema_version!r}, expected 1 or 2",
    )
    weapons = data.get("weapons")
    if not isinstance(weapons, list) or not weapons:
        checker.bad(f"{label}: 'weapons' array is missing or empty")
        return []

    ids = [w.get("id") for w in weapons if isinstance(w, dict)]
    missing = [wid for wid in REQUIRED_WEAPON_IDS if wid not in ids]
    duplicates = sorted({wid for wid in ids if ids.count(wid) > 1})
    checker.check(
        not missing,
        f"{label}: all {len(REQUIRED_WEAPON_IDS)} required weapon ids present",
        f"{label}: missing required weapon ids: {missing}",
    )
    checker.check(
        not duplicates,
        f"{label}: weapon ids are unique",
        f"{label}: duplicate weapon ids: {duplicates}",
    )

    problems: list[str] = []
    archetypes_seen: dict[str, str] = {}
    for index, weapon in enumerate(weapons):
        who = f"weapons[{index}]"
        if not isinstance(weapon, dict):
            problems.append(f"{who}: entry is not a table")
            continue
        wid = weapon.get("id")
        if is_nonempty_str(wid):
            who = f"weapons[{index}] '{wid}'"
        else:
            problems.append(f"{who}: missing/empty id")
        for field in WEAPON_REQUIRED_FIELDS:
            if field not in weapon:
                problems.append(f"{who}: missing field '{field}'")
        if weapon.get("fire_mode") not in FIRE_MODES:
            problems.append(f"{who}: fire_mode {weapon.get('fire_mode')!r} not in {sorted(FIRE_MODES)}")
        for field in ("rpm", "damage"):
            if field in weapon and not (is_number(weapon.get(field)) and weapon.get(field) > 0):
                problems.append(f"{who}: '{field}' must be > 0")
        recoil = weapon.get("recoil")
        if not isinstance(recoil, dict):
            problems.append(f"{who}: missing [weapons.recoil] table")
        else:
            missing_keys = [k for k in RECOIL_KEYS if k not in recoil]
            if missing_keys:
                problems.append(f"{who}: recoil table missing keys {missing_keys}")
            else:
                for k in RECOIL_KEYS:
                    if not is_number(recoil.get(k)):
                        problems.append(f"{who}: recoil.{k} must be numeric, got {recoil.get(k)!r}")
                if is_number(recoil.get("max_shots")) and recoil["max_shots"] < 1:
                    problems.append(f"{who}: recoil.max_shots must be >= 1")
                if is_number(recoil.get("reset_speed")) and recoil["reset_speed"] <= 0:
                    problems.append(f"{who}: recoil.reset_speed must be > 0")

        if wid == "long_range_tap_rifle" and weapon.get("fire_mode") != "single":
            problems.append(
                f"{who}: flagship weapon must have fire_mode == 'single' (got {weapon.get('fire_mode')!r})"
            )
        if schema_version == 2:
            validate_weapon_v2(who, weapon, problems, archetypes_seen)

    if problems:
        for problem in problems:
            checker.bad(f"{label}: {problem}")
    else:
        checker.ok(f"{label}: schema {schema_version}, {len(weapons)} weapons; all recoil tables complete; long_range_tap_rifle.fire_mode == 'single'")

    return [wid for wid in ids if isinstance(wid, str)]


# ---------------------------------------------------------------------------
# drills/*.toml
# ---------------------------------------------------------------------------

def validate_drills(content_dir: Path, weapon_ids: list[str], checker: Checker) -> None:
    drills_dir = content_dir / "drills"
    if not drills_dir.is_dir():
        checker.bad(f"drills: directory not found ({drills_dir})")
        return

    files = sorted(p for p in drills_dir.iterdir() if p.is_file() and p.suffix == ".toml")
    other_files = sorted(
        p.name for p in drills_dir.iterdir()
        if p.is_file() and p.suffix not in (".toml", ".md") and not p.name.startswith(".")
    )
    prefix_to_file: dict[int, Path] = {}
    name_problems: list[str] = []
    for path in files:
        m = DRILL_FILE_RE.match(path.name)
        if not m:
            name_problems.append(f"unexpected drill file name '{path.name}' (expected NN_snake_case.toml)")
            continue
        prefix = int(m.group(1))
        if prefix in prefix_to_file:
            name_problems.append(f"duplicate drill number prefix {prefix:02d} ({prefix_to_file[prefix].name}, {path.name})")
        prefix_to_file[prefix] = path
    missing_numbers = [n for n in range(1, EXPECTED_DRILLS + 1) if n not in prefix_to_file]
    extra_numbers = sorted(n for n in prefix_to_file if n < 1 or n > EXPECTED_DRILLS)
    if len(files) != EXPECTED_DRILLS:
        name_problems.append(f"expected exactly {EXPECTED_DRILLS} drill .toml files, found {len(files)}")
    if missing_numbers:
        name_problems.append(f"missing drill numbers: {missing_numbers}")
    if extra_numbers:
        name_problems.append(f"out-of-range drill numbers: {extra_numbers}")
    if other_files:
        name_problems.append(f"unexpected files in drills/: {other_files}")
    checker.check(
        not name_problems,
        f"drills: {EXPECTED_DRILLS} files named NN_*.toml covering 01..{EXPECTED_DRILLS}",
        "drills: file naming problems: " + "; ".join(name_problems),
    )

    seen_ids: dict[str, str] = {}
    valid_count = 0
    weapon_set = set(weapon_ids)

    for number in range(1, EXPECTED_DRILLS + 1):
        path = prefix_to_file.get(number)
        if path is None:
            continue
        problems: list[str] = []
        try:
            with path.open("rb") as fh:
                d = tomllib.load(fh)
        except (tomllib.TOMLDecodeError, OSError) as exc:
            checker.bad(f"drills/{path.name}: TOML parse error: {exc}")
            continue

        if d.get("schema_version") != 1:
            problems.append(f"schema_version is {d.get('schema_version')!r}, expected 1")
        drill_id = d.get("id")
        if not is_nonempty_str(drill_id):
            problems.append("missing/empty id")
        else:
            if drill_id in seen_ids:
                problems.append(f"duplicate id '{drill_id}' (also in {seen_ids[drill_id]})")
            else:
                seen_ids[drill_id] = path.name
        if d.get("number") != number or isinstance(d.get("number"), bool):
            problems.append(f"number is {d.get('number')!r}, expected {number}")
        if not is_nonempty_str(d.get("title")):
            problems.append("missing/empty title")
        if not is_nonempty_str(d.get("summary")):
            problems.append("missing/empty summary")
        expected_archetype = ARCHETYPES.get(number)
        if d.get("archetype") != expected_archetype:
            problems.append(f"archetype is {d.get('archetype')!r}, expected {expected_archetype!r}")
        duration = d.get("duration_s")
        if not (is_number(duration) and duration > 0):
            problems.append(f"duration_s must be > 0, got {duration!r}")
        weapon = d.get("weapon")
        if weapon not in weapon_set:
            problems.append(f"weapon {weapon!r} is not defined in weapons.toml")
        axis = d.get("axis")
        if axis not in AXES:
            problems.append(f"axis {axis!r} is not a valid axis")
        mod_required = d.get("mod_required")
        if mod_required not in ("", "grid_cover"):
            problems.append(f"mod_required {mod_required!r} must be '' or 'grid_cover'")
        elif mod_required == "grid_cover" and number != 12:
            problems.append("mod_required 'grid_cover' is only allowed on drill #12")
        flagship = d.get("flagship")
        if not isinstance(flagship, bool):
            problems.append(f"flagship must be a boolean, got {flagship!r}")
        elif flagship and number != 21:
            problems.append("flagship true is only allowed on drill #21")
        elif number == 21 and not flagship:
            problems.append("drill #21 must have flagship = true")
        games = d.get("games")
        if (not isinstance(games, list) or not games
                or not all(isinstance(g, str) and g in DRILL_GAMES for g in games)):
            problems.append(f"games must be a non-empty subset of {sorted(DRILL_GAMES)}, got {games!r}")
        elif len(set(games)) != len(games):
            problems.append(f"games has duplicates: {games!r}")
        if d.get("difficulty") not in DIFFICULTIES:
            problems.append(f"difficulty is {d.get('difficulty')!r}, expected one of {sorted(DIFFICULTIES)}")

        # Arena.
        arena = d.get("arena")
        if not isinstance(arena, dict):
            problems.append("missing [arena] table")
        else:
            if arena.get("map") not in MAPS:
                problems.append(f"arena.map {arena.get('map')!r} not in {sorted(MAPS)}")
            bmin, bmax = arena.get("bounds_min"), arena.get("bounds_max")
            if (not isinstance(bmin, list) or not isinstance(bmax, list)
                    or len(bmin) != 3 or len(bmax) != 3
                    or not all(is_number(v) for v in bmin) or not all(is_number(v) for v in bmax)):
                problems.append("arena.bounds_min / bounds_max must each be 3 numbers")
            else:
                for axis_i, axis_name in enumerate(("x", "y", "z")):
                    if not bmin[axis_i] < bmax[axis_i]:
                        problems.append(f"arena bounds {axis_name}: min {bmin[axis_i]} must be < max {bmax[axis_i]}")

        # Presets: all four with label + notes.
        presets = d.get("presets")
        if not isinstance(presets, dict):
            problems.append("missing [presets.*] tables")
        else:
            for preset in PRESETS:
                entry = presets.get(preset)
                if not isinstance(entry, dict):
                    problems.append(f"missing [presets.{preset}]")
                    continue
                for field in ("label", "notes"):
                    if not is_nonempty_str(entry.get(field)):
                        problems.append(f"presets.{preset}.{field} must be a non-empty string")

        if problems:
            checker.bad(f"drills/{path.name}: " + "; ".join(problems))
        else:
            valid_count += 1
            checker.ok(
                f"drills/{path.name}: #{number:02d} {d.get('archetype')} | weapon={weapon} | map={arena.get('map')} | axis={axis}"
            )

    if valid_count == EXPECTED_DRILLS:
        checker.ok(f"drills: all {EXPECTED_DRILLS} drills valid")
    else:
        checker.bad(f"drills: only {valid_count}/{EXPECTED_DRILLS} drills valid")


# ---------------------------------------------------------------------------

def main(argv: list[str]) -> int:
    repo_root = Path(__file__).resolve().parent.parent
    if len(argv) > 1 and not argv[1].startswith("-"):
        content_dir = Path(argv[1])
    else:
        default_dir = repo_root / "content"
        content_dir = default_dir if default_dir.is_dir() else Path("content")
    print(f"validate_content: content_dir = {content_dir}")
    if not content_dir.is_dir():
        print(f"FAIL content directory not found: {content_dir}")
        return 1

    checker = Checker()
    validate_games(content_dir, checker)
    weapon_ids = validate_weapons(content_dir, checker)
    validate_drills(content_dir, weapon_ids, checker)

    print(f"SUMMARY: {checker.passed} passed, {checker.failed} failed")
    if checker.failed:
        print("RESULT FAIL")
        return 1
    print("RESULT PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
