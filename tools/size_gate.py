#!/usr/bin/env python3
"""Download-size budget gate for Open Tactical Lab.

Usage:
    python tools/size_gate.py [--export DIR] [--dist DIR] [--base-limit-mb 350] [--full-limit-mb 500] [--json]

What is measured
----------------
* With ``--export DIR`` (release mode): every file in the exported game folder
  (e.g. ``dist/windows/`` = .exe + .pck + gdext_bridge.dll + content/) is the shipped base.
  Maps ship inside the .pck, so there is no separate map pack (maps = 0).
* With ``--dist DIR`` (CI mode): the *base* is ``DIR/base/`` -- the assembled core
  install (godot/ + content/ + one gdext_bridge binary per platform under godot/bin).
  The lazy map pack is *not* part of the base: ``DIR/base/godot/maps`` is excluded
  and counted with the maps instead. Extra maps can come from ``DIR/maps`` and from
  the repository's ``godot/maps``.
* Without ``--dist`` (repo mode): the base is the repository's ``godot/`` tree
  (excluding ``godot/maps/``, including any bridge library already in ``godot/bin/``)
  plus ``content/``. Maps come from ``godot/maps/``.

``full = base + maps``. Sizes are binary megabytes (1 MB = 1024 * 1024 bytes).
Exit code: 0 when both limits are respected, 1 when over budget, 2 on usage/IO errors.
Standard library only.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

MB = 1024 * 1024


def dir_bytes(path: Path, exclude: tuple[Path, ...] = ()) -> int:
    """Total size of regular files under *path*, skipping excluded subtrees."""
    if not path.is_dir():
        return 0
    excluded = tuple(p.resolve() for p in exclude)
    total = 0
    for item in path.rglob("*"):
        if not item.is_file():
            continue
        resolved = item.resolve()
        if any(resolved == ex or ex in resolved.parents for ex in excluded):
            continue
        try:
            total += item.stat().st_size
        except OSError:
            pass
    return total


def to_mb(num_bytes: int) -> float:
    return round(num_bytes / MB, 3)


def human_mb(num_bytes: int) -> str:
    return f"{num_bytes / MB:8.2f} MB"


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Open Tactical Lab size gate (base <= 350 MB, full <= 500 MB).")
    parser.add_argument("--export", metavar="DIR", default=None,
                        help="exported game folder (e.g. dist/windows): every file in it is measured against the base budget")
    parser.add_argument("--dist", metavar="DIR", default=None,
                        help="assembled distribution directory containing base/ (and optionally maps/)")
    parser.add_argument("--base-limit-mb", type=float, default=350.0, help="base (without maps) budget in MB (default 350)")
    parser.add_argument("--full-limit-mb", type=float, default=500.0, help="full (base + maps) budget in MB (default 500)")
    parser.add_argument("--json", action="store_true", help="print a single JSON object instead of a table")
    args = parser.parse_args(argv[1:])

    repo_root = Path(__file__).resolve().parent.parent
    repo_godot = repo_root / "godot"
    repo_content = repo_root / "content"
    repo_maps = repo_godot / "maps"

    if args.export is not None:
        mode = "export"
        export_dir = Path(args.export)
        if not export_dir.is_dir():
            print(f"error: --export directory not found: {export_dir}", file=sys.stderr)
            return 2
        base_parts = []
        base_bytes = 0
        for entry in sorted(export_dir.iterdir(), key=lambda p: p.name.lower()):
            if entry.name.startswith("_"):
                continue
            size = dir_bytes(entry) if entry.is_dir() else entry.stat().st_size
            base_parts.append((entry.name + ("/" if entry.is_dir() else ""), size))
            base_bytes += size
        maps_bytes = 0
        map_parts = []
        dist_maps_bytes = 0
    elif args.dist is not None:
        mode = "dist"
        dist_dir = Path(args.dist)
        if not dist_dir.is_dir():
            print(f"error: --dist directory not found: {dist_dir}", file=sys.stderr)
            return 2
        base_dir = dist_dir / "base"
        if not base_dir.is_dir():
            print(f"error: {base_dir} not found (expected dist/base/ with godot/, content/ and the bridge binary)", file=sys.stderr)
            return 2
        dist_maps = dist_dir / "maps"
        # The lazy map pack is excluded from the base and measured as "maps".
        base_bytes = dir_bytes(base_dir, exclude=(base_dir / "godot" / "maps", dist_maps))
        dist_maps_bytes = dir_bytes(dist_maps)
        repo_maps_bytes = dir_bytes(repo_maps)
        maps_bytes = dist_maps_bytes + repo_maps_bytes
        base_parts = [("dist/base (godot/ + content/ + bridge)", base_bytes)]
        map_parts = []
        if dist_maps.is_dir():
            map_parts.append(("dist/maps", dist_maps_bytes))
        if repo_maps.is_dir():
            map_parts.append(("godot/maps", repo_maps_bytes))
    else:
        mode = "repo"
        if not repo_godot.is_dir():
            print(f"error: godot/ directory not found under {repo_root}", file=sys.stderr)
            return 2
        godot_core_bytes = dir_bytes(repo_godot, exclude=(repo_maps,))
        content_bytes = dir_bytes(repo_content)
        base_bytes = godot_core_bytes + content_bytes
        maps_bytes = dir_bytes(repo_maps)
        base_parts = [("godot/ (without maps/)", godot_core_bytes), ("content/", content_bytes)]
        map_parts = [("godot/maps/", maps_bytes)] if repo_maps.is_dir() else []
        dist_maps_bytes = 0

    full_bytes = base_bytes + maps_bytes
    base_mb = base_bytes / MB
    maps_mb = maps_bytes / MB
    full_mb = full_bytes / MB
    base_ok = base_mb <= args.base_limit_mb
    full_ok = full_mb <= args.full_limit_mb
    passed = base_ok and full_ok

    if args.json:
        payload = {
            "mode": mode,
            "base_bytes": base_bytes,
            "base_mb": to_mb(base_bytes),
            "base_limit_mb": args.base_limit_mb,
            "base_ok": base_ok,
            "maps_bytes": maps_bytes,
            "maps_mb": to_mb(maps_bytes),
            "full_bytes": full_bytes,
            "full_mb": to_mb(full_bytes),
            "full_limit_mb": args.full_limit_mb,
            "full_ok": full_ok,
            "passed": passed,
            "files": [{"name": name, "bytes": size} for name, size in base_parts] if mode == "export" else [],
        }
        print(json.dumps(payload, indent=2))
        return 0 if passed else 1

    print(f"Open Tactical Lab - size gate (mode: {mode})")
    print(f"{'component':<46}{'size':>12}")
    print("-" * 58)
    for name, size in base_parts:
        print(f"{name:<46}{human_mb(size):>12}")
    for name, size in map_parts:
        print(f"{name:<46}{human_mb(size):>12}")
    print("-" * 58)
    base_status = "OK" if base_ok else "OVER BUDGET"
    full_status = "OK" if full_ok else "OVER BUDGET"
    print(f"{'BASE (without maps) limit ' + format(args.base_limit_mb, 'g') + ' MB':<46}{human_mb(base_bytes):>12}  {base_status}")
    print(f"{'FULL (base + maps) limit ' + format(args.full_limit_mb, 'g') + ' MB':<46}{human_mb(full_bytes):>12}  {full_status}")
    print(f"RESULT: {'PASS' if passed else 'FAIL'}")
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
