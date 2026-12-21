#!/usr/bin/env python3
"""Use this checkout's client and load just one section of its manual."""

import os
from pathlib import Path
import re
import runpy
import sys


ROOT = Path(__file__).resolve().parents[4]
TOPICS = {
    "start": "Start a session",
    "scripts": "Reuse a saved program",
    "inspect": "Inspect sprite quality",
    "loop": "Inspect loops and sprite structure",
    "render": "Inspect a region or compare edits",
    "compose": "Compose edits on one cel",
    "align": "Align animation frames",
    "cleanup": "Clean up artwork",
    "transform": "Transform artwork",
    "mask": "Select and mask pixels",
    "colors": "Analyze and edit colors",
    "layers": "Edit layers, frames and cels",
    "tiles": "Edit tilemaps and tilesets",
    "tags": "Animate and play a preview",
    "retime": "Retime an animation",
    "tween": "Tween a cel",
    "play": "Playback controls",
    "import": "Import sprite sheets",
    "export": "Export sprite sheets and GIFs",
    "batch": "Batch export assets",
    "draw": "Draw on a cel",
}


def guide(topic):
    if topic not in TOPICS:
        raise SystemExit("Choose a topic from " + ", ".join(TOPICS))
    manual = (ROOT / "docs" / "agent-control.md").read_text(encoding="utf-8")
    # Skip subtopics unless requested, except for the launch instructions.
    heading = r"^## " if topic == "start" else r"^#{2,3} "
    for section in re.split(heading, manual, flags=re.MULTILINE):
        if section.partition("\n")[0] == TOPICS[topic]:
            return section.strip().replace("python3 misc/agent-control.py", 'python3 "$A"')
    raise SystemExit("Missing guide section for " + topic)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--guide"]:
        print(guide(sys.argv[2] if len(sys.argv) == 3 else None))
    else:
        binary = "aseprite.exe" if os.name == "nt" else "aseprite"
        executable = ROOT / "build" / "agent-gui" / "bin" / binary
        if executable.is_file():
            os.environ.setdefault("ASEPRITE", str(executable))
        runpy.run_path(str(ROOT / "misc" / "agent-control.py"), run_name="__main__")
