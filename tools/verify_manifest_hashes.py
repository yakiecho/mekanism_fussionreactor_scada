#!/usr/bin/env python3
"""Verify SHA-256 digests for every SCADA runtime file listed in version.json."""

from __future__ import annotations

import argparse
import hashlib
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


def digest(path: str) -> str:
    return hashlib.sha256((ROOT / path).read_bytes()).hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--write", action="store_true", help="Refresh hashes in version.json.")
    args = parser.parse_args()

    manifest = json.loads(VERSION_FILE.read_text(encoding="utf-8"))
    expected_paths = runtime_paths()
    entries = manifest.get("files")
    if not isinstance(entries, list):
        raise RuntimeError("version.json has no files array")

    by_path = {
        item.get("path"): item
        for item in entries
        if isinstance(item, dict) and isinstance(item.get("path"), str)
    }
    if "version.json" in by_path and args.write:
        entries[:] = [
            item for item in entries
            if not (isinstance(item, dict) and item.get("path") == "version.json")
        ]
        by_path.pop("version.json", None)

    missing = sorted(set(expected_paths) - set(by_path))
    extra = sorted(set(by_path) - set(expected_paths))
    if missing or extra:
        raise RuntimeError(
            "Runtime manifest mismatch. Missing: "
            + (", ".join(missing) or "none")
            + "; extra: "
            + (", ".join(extra) or "none")
        )

    errors = []
    for path in expected_paths:
        item = by_path[path]
        expected_keys = {"path"} if path == "version.json" else {"path", "sha256"}

        if path == "version.json":
            if args.write:
                item.clear()
                item["path"] = path
            elif set(item) != expected_keys:
                errors.append("version.json: manifest entry must contain only path")
            continue

        actual = digest(path)
        stored = item.get("sha256")
        if args.write:
            item.clear()
            item["path"] = path
            item["sha256"] = actual
        else:
            if set(item) != expected_keys:
                errors.append(
                    f"{path}: manifest entry must contain only path and sha256"
                )
            if stored != actual:
                errors.append(
                    f"{path}: expected {stored or '<missing>'}, actual {actual}"
                )

    if args.write:


        VERSION_FILE.write_text(
            json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )
        print(f"Updated SHA-256 values for {len(expected_paths) - 1} runtime files.")
        return 0

    if errors:
        print("Runtime SHA-256 validation failed:", file=sys.stderr)
        for error in errors:
            print(f"  {error}", file=sys.stderr)
        return 1

    print(f"SHA-256 validation passed for {len(expected_paths) - 1} runtime files.")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, json.JSONDecodeError, RuntimeError) as exc:
        print(f"verify_manifest_hashes: {exc}", file=sys.stderr)
        raise SystemExit(1)
