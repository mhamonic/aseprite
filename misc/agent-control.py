#!/usr/bin/env python3
"""Send one JSON request to an opt-in Agent Control session."""

import argparse
import json
import math
import os
from pathlib import Path
import sys
import time
import uuid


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
    parser.add_argument("--session", type=Path, default=os.getenv("ASEPRITE_AGENT_DIR"),
                        help="session directory copied from Aseprite")
    parser.add_argument("--timeout", type=float, default=30, help="seconds to wait for Aseprite")
    parser.add_argument("request", nargs="?", help="JSON request (defaults to stdin)")
    args = parser.parse_args()
    if not args.session or not args.session.is_dir():
        parser.error("Set ASEPRITE_AGENT_DIR or --session to an open session directory")
    if not math.isfinite(args.timeout) or args.timeout <= 0:
        parser.error("--timeout must be a positive number of seconds")
    try:
        request = json.loads(args.request) if args.request is not None else json.load(sys.stdin)
        result = send(args.session, request, args.timeout)
    except (ValueError, OSError) as error:
        result = {"ok": False, "error": str(error)}
    print(json.dumps(result, separators=(",", ":")))
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
