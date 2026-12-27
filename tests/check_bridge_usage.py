#!/usr/bin/env python3
"""Static guard for the GDScript <-> gdext_bridge boundary.

Checks
------
1. Bridge method usage. Every dynamic call in ``godot/**/*.gd`` that targets the
   bridge autoload children (``input_cal`` -> InputCalNode, ``runner`` ->
   DrillRunnerNode, ``telemetry`` -> TelemetryNode) must name a method listed in
   ``godot/bridge_api.txt``.

   Detected forms:
     * ``input_cal.call("name", ...)`` / ``runner.call("name")`` / ``telemetry.call("name")``
       (also ``Services.input_cal.call("name", ...)`` and single-quoted names)
     * ``input_cal.name(...)`` / ``runner.name(...)`` / ``telemetry.name(...)``
     * the same two forms through a local alias such as
       ``var telemetry: Node = Ui.bridge(svc, "telemetry")``,
       ``var ic: Node = _input_cal()`` or ``_runner = runner``.

2. Resource references. Every literal ``preload("res://...")`` / ``load("res://...")``
   in ``godot/**/*.gd`` and every ``path="res://..."`` in ``godot/**/*.tscn`` must
   resolve to an existing file below ``godot/``. Literal strings containing ``%s``
   are format templates and are skipped.

Exit code is 0 when everything passes, 1 otherwise. Python 3 stdlib only.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

PROPS = ("input_cal", "runner", "telemetry")
PROP_TO_CLASS = {
    "input_cal": "InputCalNode",
    "runner": "DrillRunnerNode",
    "telemetry": "TelemetryNode",
}

# Object / Node methods that may legitimately be called on a bridge node without
# being part of the bridge manifest (signal wiring, lifecycle, generic access).
NODE_BUILTINS = {
    "add_child", "add_sibling", "add_to_group", "call", "call_deferred",
    "callv", "can_process", "connect", "disconnect", "duplicate", "emit_signal",
    "find_child", "free", "get", "get_child", "get_child_count", "get_children",
    "get_class", "get_index", "get_meta", "get_name", "get_node",
    "get_node_or_null", "get_parent", "get_path", "get_script", "get_tree",
    "has_meta", "has_method", "has_signal", "is_connected", "is_inside_tree",
    "is_node_ready", "is_queued_for_deletion", "move_child", "notify_deferred",
    "queue_free", "remove_child", "remove_from_group", "remove_meta",
    "request_ready", "set", "set_deferred", "set_meta", "set_name",
    "set_process", "set_process_input", "set_process_unhandled_input",
    "set_process_unhandled_key_input", "tr", "tr_n",
}

IDENT = r"[A-Za-z_][A-Za-z0-9_]*"


class Report:
    def __init__(self) -> None:
        self.failures: list[str] = []
        self.passes: list[str] = []
        self.info: list[str] = []

    def pass_(self, message: str) -> None:
        self.passes.append(message)

    def fail(self, message: str) -> None:
        self.failures.append(message)


# ---------------------------------------------------------------------------
# Small GDScript helpers
# ---------------------------------------------------------------------------

def strip_comment(line: str) -> str:
    """Remove a trailing ``#`` comment while respecting string literals."""
    out: list[str] = []
    i = 0
    n = len(line)
    quote = ""
    while i < n:
        ch = line[i]
        if quote:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(line[i + 1])
                i += 2
                continue
            if ch == quote:
                quote = ""
            i += 1
            continue
        if ch in ('"', "'"):
            quote = ch
            out.append(ch)
            i += 1
            continue
        if ch == "#":
            break
        out.append(ch)
        i += 1
    return "".join(out)


def code_lines(text: str) -> list[tuple[int, str]]:
    """(1-based line number, line without comments)."""
    result: list[tuple[int, str]] = []
    for idx, raw in enumerate(text.splitlines(), 1):
        result.append((idx, strip_comment(raw)))
    return result


def strip_strings(code: str) -> str:
    return re.sub(r'"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'', '""', code)


# ---------------------------------------------------------------------------
# Manifest
# ---------------------------------------------------------------------------

def load_manifest(api_path: Path) -> dict[str, set[str]] | None:
    if not api_path.is_file():
        return None
    classes: dict[str, set[str]] = {}
    for raw in api_path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        m = re.match(r"^(\w+)\.(\w+)\s*\(([^)]*)\)\s*->", line)
        if not m:
            continue
        cls, member = m.group(1), m.group(2)
        classes.setdefault(cls, set()).add(member)
    return classes


# ---------------------------------------------------------------------------
# Bridge call detection
# ---------------------------------------------------------------------------

def find_bridge_helpers(lines: list[tuple[int, str]]) -> dict[str, str]:
    """Functions whose body simply returns ``Ui.bridge(..., "<prop>")``."""
    helpers: dict[str, str] = {}
    func_re = re.compile(r"^(\s*)(?:static\s+)?func\s+(" + IDENT + r")\s*\(")
    bridge_re = re.compile(r'Ui\.bridge\s*\([^\n]*["\'](input_cal|runner|telemetry)["\']')
    i = 0
    while i < len(lines):
        _, code = lines[i]
        m = func_re.match(code)
        if not m:
            i += 1
            continue
        indent = len(m.group(1).expandtabs(4))
        fname = m.group(2)
        j = i + 1
        body: list[str] = []
        while j < len(lines):
            _, body_code = lines[j]
            if body_code.strip() == "":
                j += 1
                continue
            body_indent = len(body_code) - len(body_code.lstrip(" \t"))
            if body_indent <= indent:
                break
            body.append(body_code)
            j += 1
        joined = "\n".join(body)
        bm = bridge_re.search(joined)
        if bm and len([b for b in body if b.strip() and not b.strip().startswith("#")]) <= 2:
            helpers[fname] = bm.group(1)
        i = j
    return helpers


def find_aliases(lines: list[tuple[int, str]], helpers: dict[str, str]) -> dict[str, str]:
    """Map local variable names to a bridge property."""
    aliases: dict[str, str] = {}
    assign_re = re.compile(
        r"^\s*(?:var\s+)?(" + IDENT + r")\s*(?::\s*[A-Za-z_][\w\[\], ]*)?\s*:?=\s*(.+?)\s*$"
    )
    helper_re = re.compile(r"^(?:self\.)?(" + IDENT + r")\s*\(\s*\)$")
    bridge_re = re.compile(r'Ui\.bridge\s*\([^\n]*["\'](input_cal|runner|telemetry)["\']')
    for _, code in lines:
        m = assign_re.match(code)
        if not m or "==" in code.rsplit("=", 1)[0][-1:]:
            continue
        var_name, rhs = m.group(1), m.group(2).strip()
        if rhs.startswith("="):  # ==
            continue
        prop: str | None = None
        bm = bridge_re.search(rhs)
        if bm:
            prop = bm.group(1)
        elif rhs in PROPS or rhs.lstrip("_") in PROPS and rhs.startswith("_"):
            prop = rhs.lstrip("_")
        elif re.search(r"\.(" + "|".join(PROPS) + r")$", rhs):
            prop = rhs.rsplit(".", 1)[1]
        else:
            hm = helper_re.match(rhs)
            if hm and hm.group(1) in helpers:
                prop = helpers[hm.group(1)]
        if prop is None and var_name in PROPS:
            prop = var_name
        if prop is not None:
            aliases[var_name] = prop
    # A variable literally named like a property always refers to that property
    # unless a more specific assignment was found above.
    for p in PROPS:
        aliases.setdefault(p, p)
    return aliases


def check_bridge_calls(gd_files: list[Path], godot_dir: Path, manifest: dict[str, set[str]], report: Report) -> None:
    call_re = re.compile(r"\b(" + "|".join(PROPS) + r")\s*\.\s*call\s*\(\s*[\"'](" + IDENT + r")[\"']")
    direct_re = re.compile(r"\b(" + "|".join(PROPS) + r")\s*\.\s*(" + IDENT + r")\s*\(")
    usage: dict[tuple[str, str], list[str]] = {}
    checked = 0

    def record(prop: str, method: str, rel: str, line_no: int, source: str) -> None:
        nonlocal checked
        checked += 1
        cls = PROP_TO_CLASS[prop]
        allowed = manifest.get(cls, set())
        if method in allowed:
            key = (prop, method)
            loc = f"{rel}:{line_no}"
            usage.setdefault(key, [])
            if loc not in usage[key]:
                usage[key].append(loc)
        else:
            report.fail(f"{rel}:{line_no}: {source} -> {cls}.{method}() is NOT in godot/bridge_api.txt")

    for path in gd_files:
        rel = path.relative_to(godot_dir.parent).as_posix()
        text = path.read_text(encoding="utf-8", errors="replace")
        lines = code_lines(text)
        helpers = find_bridge_helpers(lines)
        aliases = find_aliases(lines, helpers)

        alias_call_res = [
            (name, re.compile(r"(?<![\w.])" + re.escape(name) + r"\s*\.\s*call\s*\(\s*[\"'](" + IDENT + r")[\"']"))
            for name, prop in aliases.items()
            if name not in PROPS
        ]
        alias_direct_res = [
            (name, re.compile(r"(?<![\w.])" + re.escape(name) + r"\s*\.\s*(" + IDENT + r")\s*\("))
            for name in aliases
            if name not in PROPS
        ]
        helper_call_res = [
            (fname, prop, re.compile(r"(?<![\w.])" + re.escape(fname) + r"\s*\(\s*\)\s*\.\s*call\s*\(\s*[\"'](" + IDENT + r")[\"']"))
            for fname, prop in helpers.items()
        ]

        for line_no, code in lines:
            if "call(" not in code and "(" not in code:
                continue
            # 1. literal property .call("name")
            for m in call_re.finditer(code):
                record(m.group(1), m.group(2), rel, line_no, m.group(0))
            # 2. literal property .name(
            direct_code = strip_strings(code)
            for m in direct_re.finditer(direct_code):
                prop, method = m.group(1), m.group(2)
                if method in NODE_BUILTINS:
                    continue
                record(prop, method, rel, line_no, f"{prop}.{method}(")
            # 3. aliases
            for name, rx in alias_call_res:
                for m in rx.finditer(code):
                    record(aliases[name], m.group(1), rel, line_no, m.group(0))
            for name, rx in alias_direct_res:
                for m in rx.finditer(direct_code):
                    method = m.group(1)
                    if method == "call" or method in NODE_BUILTINS:
                        continue
                    record(aliases[name], method, rel, line_no, f"{name}.{method}(")
            # 4. helper().call("name")
            for fname, prop, rx in helper_call_res:
                for m in rx.finditer(code):
                    record(prop, m.group(1), rel, line_no, m.group(0))

    if not manifest:
        report.fail("godot/bridge_api.txt missing or has no entries")
        return
    if checked == 0:
        report.fail("no bridge calls found in godot/**/*.gd (expected at least one)")
        return
    for (prop, method) in sorted(usage):
        locs = ", ".join(usage[(prop, method)])
        report.pass_(f"{PROP_TO_CLASS[prop]}.{method}  <-  {locs}")
    report.info.append(f"{checked} bridge call site(s) across {len(usage)} manifest method(s) checked")


# ---------------------------------------------------------------------------
# res:// references
# ---------------------------------------------------------------------------

RES_GD_RE = re.compile(r"\b(?:preload|load)\s*\(\s*[\"']res://([^\"']+)[\"']\s*\)")
RES_TSCN_RE = re.compile(r"\bpath\s*=\s*[\"']res://([^\"']+)[\"']")


def check_resources(gd_files: list[Path], tscn_files: list[Path], godot_dir: Path, report: Report) -> None:
    checked = 0
    missing = 0
    for path in gd_files:
        rel = path.relative_to(godot_dir.parent).as_posix()
        for line_no, code in code_lines(path.read_text(encoding="utf-8", errors="replace")):
            for m in RES_GD_RE.finditer(code):
                target = m.group(1)
                checked += 1
                if "%s" in target:
                    continue
                full = godot_dir / target.replace("\\", "/")
                if not full.is_file():
                    missing += 1
                    report.fail(f"{rel}:{line_no}: res://{target} does not resolve to a file under godot/")
    for path in tscn_files:
        rel = path.relative_to(godot_dir.parent).as_posix()
        for line_no, raw in enumerate(path.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
            for m in RES_TSCN_RE.finditer(raw):
                target = m.group(1)
                checked += 1
                if "%s" in target:
                    continue
                full = godot_dir / target.replace("\\", "/")
                if not full.is_file():
                    missing += 1
                    report.fail(f"{rel}:{line_no}: res://{target} does not resolve to a file under godot/")
    if missing == 0:
        report.pass_(f"{checked} literal res:// reference(s) resolve under godot/")
    report.info.append(f"{checked} literal res:// reference(s) checked")


# ---------------------------------------------------------------------------

def collect_files(godot_dir: Path) -> tuple[list[Path], list[Path]]:
    gd_files: list[Path] = []
    tscn_files: list[Path] = []
    for path in sorted(godot_dir.rglob("*")):
        if not path.is_file():
            continue
        parts = path.relative_to(godot_dir).parts
        # Skip Godot's generated cache / hidden folders and addons.
        if any(p.startswith(".") for p in parts[:-1]):
            continue
        if path.suffix == ".gd":
            gd_files.append(path)
        elif path.suffix == ".tscn":
            tscn_files.append(path)
    return gd_files, tscn_files


def main(argv: list[str]) -> int:
    repo_root = Path(__file__).resolve().parent.parent
    godot_dir = repo_root / "godot"
    api_path = godot_dir / "bridge_api.txt"

    for arg in argv[1:]:
        if arg.startswith("--godot="):
            godot_dir = Path(arg.split("=", 1)[1]).resolve()
            api_path = godot_dir / "bridge_api.txt"

    report = Report()
    if not godot_dir.is_dir():
        print(f"FAIL godot/ directory not found: {godot_dir}")
        return 1

    manifest = load_manifest(api_path)
    if manifest is None:
        print(f"FAIL manifest not found: {api_path}")
        return 1
    method_count = sum(len(v) for v in manifest.values())
    report.info.append(f"manifest: {len(manifest)} classes, {method_count} methods (godot/bridge_api.txt)")

    gd_files, tscn_files = collect_files(godot_dir)
    report.info.append(f"scanned: {len(gd_files)} .gd file(s), {len(tscn_files)} .tscn file(s) under godot/")

    check_bridge_calls(gd_files, godot_dir, manifest, report)
    check_resources(gd_files, tscn_files, godot_dir, report)

    for line in report.info:
        print(f"INFO {line}")
    for line in report.passes:
        print(f"PASS {line}")
    for line in report.failures:
        print(f"FAIL {line}")

    if report.failures:
        print(f"RESULT FAIL - {len(report.failures)} problem(s), {len(report.passes)} check(s) passed")
        return 1
    print(f"RESULT PASS - {len(report.passes)} check(s), 0 problems")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
