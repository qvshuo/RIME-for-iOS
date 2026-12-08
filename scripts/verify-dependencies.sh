#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RIME_ROOT="${RIME_ROOT:-$ROOT/../librime}"

python3 - "$ROOT" "$RIME_ROOT" "${1:-}" <<'PYCODE'
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

root, sources, mode = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
if mode not in ("", "--sources", "--prepare", "--binaries", "--record"):
    sys.exit("usage: verify-dependencies.sh [--sources|--prepare|--binaries|--record]")

manifest_path = Path(os.environ.get("DEPENDENCY_MANIFEST", root / "Frameworks/versions.json"))
frameworks = Path(os.environ.get("FRAMEWORKS_DIR", root / "Frameworks"))
manifest = json.loads(manifest_path.read_text())

def digest(path):
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(chunk)
    return checksum.hexdigest()

if mode != "--binaries":
    for relative, expected in manifest["sources"].items():
        checkout = sources / relative
        command = ["git", "-C", str(checkout)]
        actual = subprocess.check_output(command + ["rev-parse", "HEAD"], text=True).strip()
        if actual != expected:
            sys.exit(f"source mismatch: {relative}: {actual}, expected {expected}")
        diff = subprocess.check_output(command + ["diff", "--binary", "--ignore-submodules=all", "HEAD"])
        patch = manifest["patches"].get(relative)
        if patch:
            patch_path = root / "scripts/patches" / (patch + ".patch")
            if mode == "--prepare" and not diff:
                subprocess.run(command + ["apply", str(patch_path)], check=True)
                diff = subprocess.check_output(command + ["diff", "--binary", "--ignore-submodules=all", "HEAD"])
            if diff != patch_path.read_bytes():
                sys.exit(f"source differs from the declared build patch: {relative}")
        elif diff:
            sys.exit(f"source has local modifications: {relative}")

    archives = {
        "boost": "boost_" + manifest["boost"].replace(".", "_") + ".tar.bz2",
        "lua": "lua-" + manifest["lua"] + ".tar.gz",
    }
    for component, archive in archives.items():
        path = sources / "deps" / archive
        if not path.is_file() or digest(path) != manifest["archives"][component]:
            sys.exit(f"missing or incorrect upstream archive: {path}")

if mode not in ("--sources", "--prepare"):
    actual = {
        str(Path("Frameworks") / path.relative_to(frameworks)): digest(path)
        for path in sorted(frameworks.rglob("*.a"))
    }
    if mode == "--record":
        if actual.keys() != manifest["binaries"].keys():
            sys.exit("framework inventory differs from the declared device and simulator slices")
        manifest["binaries"] = actual
        manifest_path.write_text(json.dumps(manifest, indent=2) + "\n")
    elif actual != manifest["binaries"]:
        sys.exit("framework hashes differ; verify build provenance before recording")

print(f"Verified librime {manifest['librime']} dependencies ({mode or 'sources + binaries'})")
PYCODE
