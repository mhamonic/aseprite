#!/usr/bin/env python3
"""Launch a trusted Agent Control session or send one JSON request."""

import argparse
import json
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import uuid


def launch(sprite, timeout):
    command = [os.getenv("ASEPRITE", "aseprite")]
    if sprite:
        path = Path(sprite).resolve()
        if not path.is_file():
            raise ValueError(f"Sprite file not found: {sprite}")
        command.append(str(path))

    # The launcher owns this private directory until the extension claims
    # the start file. Never discover or reuse another editor's session.
    directory = Path(tempfile.mkdtemp(prefix="aseprite-agent-")).resolve()
    start = directory / "start"
    ready = directory / "ready"
    try:
        start.touch(exist_ok=False)
        editor = subprocess.Popen(
            command, env=dict(os.environ, ASEPRITE_AGENT_LAUNCH=str(directory)),
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            start_new_session=True)
        deadline = time.monotonic() + timeout
        while not ready.exists():
            if editor.poll() is not None:
                raise RuntimeError("Aseprite exited before Agent Control started")
            if time.monotonic() >= deadline:
                # Cancel atomically against the extension's start -> ready rename.
                start.unlink(missing_ok=True)
                if ready.exists():
                    break
                raise TimeoutError("Timed out. Check the Agent Control installation and file access.")
            time.sleep(0.05)
        ready.unlink()
        return directory
    except BaseException:
        start.unlink(missing_ok=True)
        if directory.is_dir() and not any(directory.iterdir()):
            directory.rmdir()
        raise


def send(directory, request, timeout):
    payload = json.dumps(request, ensure_ascii=False, allow_nan=False).encode("utf-8")
    if len(payload) > 65536:
        raise ValueError("Request exceeds 64 KiB")
    token = uuid.uuid4().hex
    draft = directory / (token + ".draft")
    queued = directory / (token + ".request")
    response = directory / (token + ".response")
    try:
        with draft.open("xb") as stream:
            stream.write(payload)
        draft.rename(queued)
        deadline = time.monotonic() + timeout
        while not response.exists():
            if time.monotonic() >= deadline:
                try:
                    queued.unlink()
                except FileNotFoundError:
                    raise TimeoutError("Request claimed. Check Aseprite before retrying.")
                raise TimeoutError("Cancelled queued request. Check the session path.")
            time.sleep(0.05)
        result = json.loads(response.read_bytes())
        response.unlink()
        return result
    finally:
        draft.unlink(missing_ok=True)
        queued.unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--launch", action="store_true",
                      help="start trusted Lua in a new Aseprite GUI and print the session path")
    mode.add_argument("--session", type=Path, default=os.getenv("ASEPRITE_AGENT_DIR") or None,
                      help="session directory copied from Aseprite")
    parser.add_argument("--timeout", type=float, default=30, help="seconds to wait for Aseprite")
    parser.add_argument("request", nargs="?", metavar="REQUEST_OR_SPRITE",
                        help="JSON request (defaults to stdin), or an optional sprite file with --launch")
    args = parser.parse_args()
    if not math.isfinite(args.timeout) or args.timeout <= 0:
        parser.error("--timeout must be a positive number of seconds")
    if args.launch:
        try:
            print(launch(args.request, args.timeout))
            return 0
        except (ValueError, OSError, RuntimeError) as error:
            print(f"Launch failed: {error}", file=sys.stderr)
            return 1
    if not args.session or not args.session.is_dir():
        parser.error("Set ASEPRITE_AGENT_DIR or --session to an open session directory")
    try:
        request = json.loads(args.request) if args.request is not None else json.load(sys.stdin)
        result = send(args.session, request, args.timeout)
    except (ValueError, OSError) as error:
        result = {"ok": False, "error": str(error)}
    print(json.dumps(result, separators=(",", ":")))
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
