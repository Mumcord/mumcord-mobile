# SPDX-License-Identifier: AGPL-3.0-only
"""Copies the desktop's emoji data into the bridge, where reactions and the emoji picker use it.

The Mumcord repository holds the emoji list and the names and search keywords of every language
(`assets/emoji/emoji.json` and `assets/emoji/names/<lang>.json`, Mumcord spec 27 FR-27.2 …
FR-27.5). The bridge compiles them in (`bridge/src/emoji.rs`), so the phones know the same emoji
as the desktop: the ones a reaction may carry. The engine does not export them, and a build
cannot reach into the engine's checkout, so this script copies them from the commit pinned in
engine.lock.toml, checked out into .engine/ by `scripts/testenv.sh fetch`. The pictures are not
copied: the phones draw emoji with their own emoji font (mobile spec, section 13).

    python3 scripts/emoji_data.py generate   # writes bridge/emoji/
    python3 scripts/emoji_data.py check      # fails when bridge/emoji/ differs from the pin
"""

import argparse
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
SOURCE = REPO / ".engine" / "assets" / "emoji"
TARGET = REPO / "bridge" / "emoji"


def wanted() -> dict[str, bytes]:
    """The files of the pinned engine, by their path below bridge/emoji/."""
    if not (SOURCE / "emoji.json").is_file():
        sys.exit("emoji_data: .engine/assets/emoji is missing; run scripts/testenv.sh fetch first")
    files = {"emoji.json": (SOURCE / "emoji.json").read_bytes()}
    for path in sorted((SOURCE / "names").glob("*.json")):
        files[f"names/{path.name}"] = path.read_bytes()
    return files


def present() -> dict[str, bytes]:
    if not TARGET.is_dir():
        return {}
    return {
        path.relative_to(TARGET).as_posix(): path.read_bytes()
        for path in TARGET.rglob("*.json")
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("command", choices=["generate", "check"])
    command = parser.parse_args().command
    files = wanted()
    if command == "check":
        have = present()
        stale = sorted(name for name in files.keys() | have.keys() if files.get(name) != have.get(name))
        if stale:
            sys.exit(
                "emoji_data: bridge/emoji/ differs from the pinned engine: "
                + ", ".join(stale)
                + "\nRun python3 scripts/emoji_data.py generate"
            )
        return
    for name in present().keys() - files.keys():
        (TARGET / name).unlink()
    for name, data in files.items():
        path = TARGET / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)


if __name__ == "__main__":
    main()
