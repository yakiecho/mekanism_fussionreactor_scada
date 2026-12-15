#!/usr/bin/env python3
"""Build a CDN manifest pinned to the source commit that CI has validated."""

from __future__ import annotations

import hashlib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RUNTIME_FILES = [
    "AlarmManager.lua",
    "AutoController.lua",
    "Base64.lua",
    "FissionReactor.lua",
    "KeycardAuth.lua",
    "KeycardCrypto.lua",
    "KeycardDB.lua",
    "Logger.lua",
    "MekanismPowerManager.lua",
    "MoreRedControl.lua",
    "SafetyController.lua",
    "alarm.dfpwm",
    "alarm2.dfpwm",
    "cardConfigurator.lua",
    "config.lua",
    "lib/ccryptolib/LICENSE",
    "lib/ccryptolib/README.md",
    "lib/ccryptolib/blake3.lua",
    "lib/ccryptolib/chacha20.lua",
    "lib/ccryptolib/config.lua",
    "lib/ccryptolib/ed25519.lua",
    "lib/ccryptolib/internal/edwards25519.lua",
    "lib/ccryptolib/internal/fp.lua",
    "lib/ccryptolib/internal/fq.lua",
    "lib/ccryptolib/internal/hw.lua",
    "lib/ccryptolib/internal/mp.lua",
    "lib/ccryptolib/internal/packing.lua",
    "lib/ccryptolib/internal/sha512.lua",
    "lib/ccryptolib/internal/util.lua",
    "lib/ccryptolib/random.lua",
    "scada.lua",
    "setup_scenario/monitor_setup.lua",
    "setup_scenario/power_setup.lua",
    "setup_scenario/system_setup.lua",
    "setup_scenario/welcome.lua",
    "sha256.lua",
    "ui.lua",
    "updater.lua",
    "version.json",
]


def main() -> None:
    source_ref = sys.argv[1] if len(sys.argv) > 1 else ""
    if not re.fullmatch(r"[0-9a-f]{40}", source_ref):
        raise SystemExit("Pass the full 40-character source commit SHA.")

    version = json.loads((ROOT / "version.json").read_text(encoding="utf-8"))
    files = []
    for relative in RUNTIME_FILES:
        path = ROOT / relative
        if not path.is_file():
            raise SystemExit(f"Runtime file is missing: {relative}")
        content = path.read_bytes()
        files.append(
            {
                "path": relative,
                "size": len(content),
                "sha256": hashlib.sha256(content).hexdigest(),
            }
        )

    manifest = {
        "schemaVersion": 1,
        "version": version["version"],
        "build": int(version["build"]),
        "sourceRef": source_ref,
        "files": files,
    }
    destination = ROOT / "manifest.json"
    destination.write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"Generated {destination.name}: {len(files)} files, source {source_ref}")


if __name__ == "__main__":
    main()
