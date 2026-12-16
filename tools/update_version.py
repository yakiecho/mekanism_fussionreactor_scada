#!/usr/bin/env python3
"""Regenerate version.json release metadata and the SCADA runtime file manifest."""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VERSION_FILE = ROOT / "version.json"
INSTALL_FILE = ROOT / "install.lua"


def load_runtime_paths() -> list[str]:
    source = INSTALL_FILE.read_text(encoding="utf-8")
    match = re.search(
        r"local RUNTIME_FILES\s*=\s*\{(.*?)\n\}",
        source,
        flags=re.DOTALL,
    )
    if not match:
        raise RuntimeError("Cannot find RUNTIME_FILES in install.lua")

    paths = re.findall(r'^\s*\["([^"]+)"\]\s*=\s*true\s*,?\s*$', match.group(1), re.MULTILINE)
    if not paths:
        raise RuntimeError("RUNTIME_FILES is empty")
    return sorted(path for path in set(paths) if path != "version.json")


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Fill version.json from the runtime file list in install.lua."
    )
    parser.add_argument("--version", help="Semantic version, for example 1.4.9")
    parser.add_argument("--build", type=int, help="Build number. Defaults to current build + 1.")
    parser.add_argument("--manifest-version", type=int, help="Explicitly set the manifest schema version. Defaults to the current value.")
    parser.add_argument("--description", help="Short release description.")
    parser.add_argument(
        "--changelog",
        action="append",
        default=[],
        help="Changelog entry. Repeat the option to add multiple entries.",
    )
    parser.add_argument("--date", help="Release date in YYYY-MM-DD format. Defaults to today (UTC).")
    args = parser.parse_args()

    try:
        current = json.loads(VERSION_FILE.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise RuntimeError(f"Cannot read version.json: {exc}") from exc

    version = args.version or str(current.get("version", "0.0.0"))
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise RuntimeError("Version must use MAJOR.MINOR.PATCH, for example 1.4.9")

    version_code = int(version.replace(".", ""))
    build = args.build if args.build is not None else int(current.get("build", 0)) + 1
    if build < 0:
        raise RuntimeError("Build number cannot be negative")

    manifest_version = args.manifest_version if args.manifest_version is not None else int(current.get("manifest_version", 0))
    if manifest_version < 1:
        raise RuntimeError("Manifest version must be a positive integer")
    date = args.date or dt.datetime.now(dt.timezone.utc).date().isoformat()
    runtime_paths = load_runtime_paths()

    files = []
    for path in runtime_paths:
        if not (ROOT / path).is_file():
            raise RuntimeError(f"Runtime file listed in install.lua does not exist: {path}")
        entry = {
            "path": path,
            "sha256": hashlib.sha256((ROOT / path).read_bytes()).hexdigest(),
        }
        files.append(entry)

    changelog = args.changelog or current.get("changelog", [])
    metadata = {
        "manifest_version": manifest_version,
        "version": version,
        "version_code": version_code,
        "build": build,
        "date": date,
        "description": args.description or current.get("description", ""),
        "changelog": changelog,
        "files": files,
    }

    VERSION_FILE.write_text(
        json.dumps(metadata, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(
        f"Updated version.json: {version} (code {version_code}), "
        f"build {build}, manifest {manifest_version}, {len(files)} runtime files."
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except RuntimeError as exc:
        print(f"update_version: {exc}", file=sys.stderr)
        raise SystemExit(1)
