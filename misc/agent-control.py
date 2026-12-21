#!/usr/bin/env python3
"""Launch a trusted Agent Control session or send one JSON request."""

import argparse
import json
import math
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
import uuid


SCRIPT_NAME = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_-]{0,63}")


def library():
    return Path(os.getenv("ASEPRITE_AGENT_SCRIPTS") or Path.home() / ".aseprite-agent" / "scripts")


def script_path(name):
    if not isinstance(name, str) or not SCRIPT_NAME.fullmatch(name):
        raise ValueError("Use 1-64 ASCII letters, digits, underscores or hyphens, with no leading hyphen")
    path = library() / (name + ".lua")
    if path.is_symlink() or (path.exists() and not path.is_file()):
        raise ValueError("Expected a regular script file")
    return path


def read_program(stream):
    data = stream.read(16385)
    if len(data) > 16384 or not data.strip() or b"\0" in data:
        raise ValueError("Expected a nonempty Lua program of at most 16 KiB")
    return data.decode("utf-8")


def load_script(name):
    with script_path(name).open("rb") as stream:
        return read_program(stream)


def resolve_script(request):
    if not isinstance(request, dict) or "script" not in request:
        return request
    if request.get("op") != "run" or "program" in request:
        raise ValueError("Use script only with run and omit program")
    resolved = request.copy()
    resolved["program"] = load_script(resolved.pop("script"))
    return resolved


def manage_scripts(args):
    if args.save_script is not None:
        path = script_path(args.save_script)
        if args.request is None:
            program = read_program(sys.stdin.buffer)
        else:
            with Path(args.request).open("rb") as stream:
                program = read_program(stream)
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        # Publish a complete file without replacing another saved program.
        draft = tempfile.NamedTemporaryFile(dir=path.parent, delete=False)
        try:
            with draft:
                draft.write(program.encode("utf-8"))
            os.link(draft.name, path)
        finally:
            os.unlink(draft.name)
        return {"ok": True, "saved": args.save_script}
    if args.request is not None:
        raise ValueError("Only --save-script accepts a source file")
    if args.list_scripts:
        names = sorted(path.stem for path in library().glob("*.lua")
                       if SCRIPT_NAME.fullmatch(path.stem) and not path.is_symlink() and path.is_file())
        return {"ok": True, "scripts": names}
    if args.show_script is not None:
        return {"ok": True, "program": load_script(args.show_script)}
    script_path(args.remove_script).unlink()
    return {"ok": True, "removed": args.remove_script}


def launch(sprite, timeout, size=None):
    command = [os.getenv("ASEPRITE", "aseprite")]
    if size is not None:
        if sprite is not None:
            raise ValueError("Choose a new canvas or an existing sprite")
        match = re.fullmatch(r"([1-9][0-9]{0,4})[xX]([1-9][0-9]{0,4})", size)
        if not match:
            raise ValueError("Expected a positive canvas size such as 32x32")
        w, h = map(int, match.groups())
        if max(w, h) > 65535 or w*h > 33554432:
            raise ValueError("New canvas exceeds 65535 per side or 33554432 pixels")
        script = Path(__file__).resolve().with_name("agent-control-new.lua")
        if not script.is_file():
            raise ValueError(f"Missing canvas startup script: {script}")
        command.extend(["--script-param", f"width={w}", "--script-param", f"height={h}",
                        "--script", str(script)])
    elif sprite:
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
    request = resolve_script(request)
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
    mode.add_argument("--new", metavar="WxH", help="launch with a new untitled RGB canvas")
    mode.add_argument("--session", type=Path, default=os.getenv("ASEPRITE_AGENT_DIR") or None,
                      help="session directory copied from Aseprite")
    mode.add_argument("--save-script", metavar="NAME", help="save trusted Lua from a file or stdin")
    mode.add_argument("--list-scripts", action="store_true", help="list saved Lua program names")
    mode.add_argument("--show-script", metavar="NAME", help="read a saved Lua program")
    mode.add_argument("--remove-script", metavar="NAME", help="delete a saved Lua program")
    parser.add_argument("--timeout", type=float, default=30, help="seconds to wait for Aseprite")
    parser.add_argument("request", nargs="?", metavar="REQUEST_OR_FILE",
                        help="JSON request, sprite with --launch or Lua file with --save-script")
    args = parser.parse_args()
    if not math.isfinite(args.timeout) or args.timeout <= 0:
        parser.error("--timeout must be a positive number of seconds")
    if args.launch or args.new is not None:
        try:
            print(launch(args.request, args.timeout, args.new))
            return 0
        except (ValueError, OSError, RuntimeError) as error:
            print(f"Launch failed: {error}", file=sys.stderr)
            return 1
    try:
        if (args.list_scripts or args.save_script is not None or
                args.show_script is not None or args.remove_script is not None):
            result = manage_scripts(args)
        else:
            if not args.session or not args.session.is_dir():
                parser.error("Set ASEPRITE_AGENT_DIR or --session to an open session directory")
            request = json.loads(args.request) if args.request is not None else json.load(sys.stdin)
            result = send(args.session, request, args.timeout)
    except (ValueError, OSError) as error:
        result = {"ok": False, "error": str(error)}
    print(json.dumps(result, separators=(",", ":")))
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
