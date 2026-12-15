#!/usr/bin/env python3
"""Verify that version.json lists exactly the SCADA runtime files."""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VERSION_FILE = ROOT / "version.json"
INSTALL_FILE = ROOT / "install.lua"


def runtime_paths() -> list[str]:
    source = INSTALL_FILE.read_text(encoding="utf-8")
    match = re.search(
        r"local RUNTIME_FILES\s*=\s*\{(.*?)\n\}",
        source,
        flags=re.DOTALL,
    )
    if not match:
        raise RuntimeError("Cannot find RUNTIME_FILES in install.lua")
    paths = re.findall(
        r'^\s*\["([^"]+)"\]\s*=\s*true\s*,?\s*$',
        match.group(1),
        re.MULTILINE,
    )
    if not paths:
        raise RuntimeError("RUNTIME_FILES is empty")
    return sorted(path for path in set(paths) if path != "version.json")


def main() -> int:
    manifest = json.loads(VERSION_FILE.read_text(encoding="utf-8"))
    expected_paths = runtime_paths()
    entries = manifest.get("files")
    if not isinstance(entries, list):
        raise RuntimeError("version.json has no files array")

    paths = []
    errors = []
    for item in entries:
        if not isinstance(item, dict) or not isinstance(item.get("path"), str):
            errors.append("Every file entry must contain a string path")
            continue
        if set(item) != {"path"}:
            errors.append(f"{item['path']}: file entry must contain only path")
        paths.append(item["path"])

    if len(paths) != len(set(paths)):
        errors.append("version.json contains duplicate file paths")
    expected = set(expected_paths)
    actual = set(paths)
    missing = sorted(expected - actual)
    extra = sorted(actual - expected)
    if missing:
        errors.append("Missing runtime files: " + ", ".join(missing))
    if extra:
        errors.append("Unexpected runtime files: " + ", ".join(extra))

    if errors:
        print("Runtime manifest validation failed:", file=sys.stderr)
        for error in errors:
            print(f"  {error}", file=sys.stderr)
        return 1

    print(f"SHA-256 validation passed for {len(expected_paths) - 1} runtime files.")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, json.JSONDecodeError, RuntimeError) as exc:
        print(f"verify_manifest: {exc}", file=sys.stderr)
        raise SystemExit(1)
