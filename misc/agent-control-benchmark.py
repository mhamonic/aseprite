#!/usr/bin/env python3
"""Measure compact JSON requests and replies for verified Aseprite edits."""

import argparse
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

TESTS = Path(__file__).resolve().parents[1] / "tests"
METHODS = ("lua", "batch", "dedicated")
# Each real preview gets a random UUID. Use the same representative one
# for scoring so identical messages cost the same on every run.
PREVIEW_ID = "74551a40-d6de-48da-bd34-74c4c824635c"


def run_cases(sizes, color_helpers=False):
    executable = shutil.which(os.getenv("ASEPRITE", "aseprite"))
    if not executable:
        raise ValueError("Set ASEPRITE to a scripting-enabled Aseprite executable")
    command = [str(Path(executable).absolute()), "-b", "--script-param",
               "sizes=" + ",".join(map(str, sizes))]
    if color_helpers:
        command.extend(["--script-param", "color_helpers=true"])
    command.extend(["--script", "scripts/agent_control_benchmark.lua"])
    with tempfile.TemporaryDirectory() as profile:
        result = subprocess.run(command, cwd=TESTS, text=True, capture_output=True,
                                env=dict(os.environ, ASEPRITE_USER_FOLDER=profile))
    if result.returncode:
        raise RuntimeError(result.stdout + result.stderr)
    cases = [json.loads(line) for line in result.stdout.splitlines() if line.strip()]
    expected = [(task, n) for n in sizes for task in ("layers", "frames")]
    if [(case["task"], case["size"]) for case in cases] != expected:
        raise RuntimeError("Missing or unexpected Aseprite benchmark results")
    return cases


def measure(calls, encoding, rates):
    def tokens(message):
        if "preview_id" in message:
            message["preview_id"] = PREVIEW_ID
        text = json.dumps(message, separators=(",", ":"), sort_keys=True)
        return len(encoding.encode_ordinary(text))

    # The model writes requests and reads tool replies. Count each once.
    output = sum(tokens(call["request"]) for call in calls)
    inputs = sum(tokens(call["reply"]) for call in calls)
    result = dict(calls=len(calls), input_tokens=inputs, output_tokens=output,
                  total_tokens=inputs + output)
    if rates:
        result["cost"] = (inputs * rates[0] + output * rates[1]) / 1_000_000
    return result


def print_table(cases, encoding, rates):
    def savings(lua, batch):
        return f"{1 - lua / batch:.1%}" if batch else "n/a"

    print(f"Compact JSON tokens ({encoding}), including preview and Apply")
    print("Task        Size  Changes     Lua   Batch   Dedicated   Lua savings vs batch")
    for case in cases:
        counts = case["measurements"]
        lua, batch, dedicated = [counts[m]["total_tokens"] for m in METHODS]
        print(f"{case['task']:<10}{case['size']:6}{case['changes']:9}"
              f"{lua:8}{batch:8}{dedicated:12}{savings(lua, batch):>20}")
    if rates:
        print(f"\nEstimated cost per task at {rates[0]:g} input, {rates[1]:g} output per million")
        print("Task        Size          Lua        Batch    Dedicated   Lua savings vs batch")
        for case in cases:
            lua, batch, dedicated = [case["measurements"][m]["cost"] for m in METHODS]
            print(f"{case['task']:<10}{case['size']:6}{lua:13.8f}{batch:13.8f}"
                  f"{dedicated:13.8f}{savings(lua, batch):>20}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sizes", type=int, nargs="+", default=[1, 8, 32, 128],
                        help="numbers of layers or frames to test (1 to 512)")
    parser.add_argument("--encoding", default="o200k_base", help="tiktoken encoding")
    parser.add_argument("--color-helpers", action="store_true",
                        help="use stage.histogram and stage.replace for the Lua frame task")
    parser.add_argument("--rates", type=float, nargs=2, metavar=("INPUT", "OUTPUT"),
                        help="estimate costs at these prices per million tokens")
    parser.add_argument("--json", action="store_true",
                        help="include input/output counts and all normalized messages")
    args = parser.parse_args()
    if not all(1 <= n <= 512 for n in args.sizes):
        parser.error("sizes must be between 1 and 512")
    if args.rates and not all(math.isfinite(r) and r >= 0 for r in args.rates):
        parser.error("rates must be finite nonnegative prices")

    try:
        import tiktoken
    except ImportError:
        parser.error("The benchmark requires tiktoken. Install with python -m pip install tiktoken")
    try:
        encoding = tiktoken.get_encoding(args.encoding)
        cases = run_cases(args.sizes, args.color_helpers)
        for case in cases:
            case["measurements"] = {
                method: measure(case["traces"][method], encoding, args.rates)
                for method in METHODS
            }
    except (OSError, ValueError, RuntimeError) as error:
        parser.exit(1, f"Benchmark failed: {error}\n")
    if args.json:
        print(json.dumps(dict(encoding=args.encoding, rates=args.rates, cases=cases), indent=2))
    else:
        print_table(cases, args.encoding, args.rates)


if __name__ == "__main__":
    main()
