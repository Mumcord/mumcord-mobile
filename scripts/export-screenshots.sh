#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
#
# Exports the attachments of an Xcode result bundle and copies the pictures among them to the
# names the tests gave them (the export names the files by an id):
#
#   scripts/export-screenshots.sh <result bundle> <attachments folder> <screenshots folder>
#
# Used by .github/workflows/ci-ios.yml for the explicit screenshots of the UI tests and the
# screen of a failed test.
set -euo pipefail

[[ $# -eq 3 ]] || { echo "usage: scripts/export-screenshots.sh <result bundle> <attachments folder> <screenshots folder>" >&2; exit 2; }
xcrun xcresulttool export attachments --path "$1" --output-path "$2"
python3 -I - "$2" "$3" <<'PY'
import json, re, shutil, sys
from pathlib import Path

source, target = Path(sys.argv[1]), Path(sys.argv[2])
target.mkdir(parents=True, exist_ok=True)
for test in json.loads((source / "manifest.json").read_text()):
    for attachment in test.get("attachments", []):
        exported = attachment["exportedFileName"]
        # "first-screen_0_<uuid>.png" becomes "first-screen.png".
        name = re.sub(r"_\d+_[0-9A-Fa-f-]{36}(?=\.\w+$)", "", attachment.get("suggestedHumanReadableName") or exported)
        # Attachments of a failed test are named after the failure; keep only characters an
        # artifact may contain.
        name = re.sub(r"[^A-Za-z0-9._ -]", "_", name)
        shutil.copyfile(source / exported, target / name)
        print(f"{exported} -> {name}")
PY
