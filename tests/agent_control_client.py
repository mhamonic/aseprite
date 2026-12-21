"""Client and skill tests. No editor session required."""

import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


CLIENT = Path(__file__).resolve().parents[1] / "misc" / "agent-control.py"
SKILL = CLIENT.parents[1] / ".agents" / "skills" / "aseprite-control"


class AgentWorkflow(unittest.TestCase):
    def test_guides_resolve(self):
        entry = runpy.run_path(str(SKILL / "scripts" / "ase.py"))
        for key in entry["TOPICS"]:
            with self.subTest(key=key):
                self.assertTrue(entry["guide"](key))
        with self.assertRaises(SystemExit):
            entry["guide"]("missing")

    def test_topic_from_both_clients(self):
        claude = CLIENT.parents[1] / ".claude" / "skills" / SKILL.name
        if claude.is_file():  # Git with core.symlinks=false stores the link as text.
            claude = claude.parent / claude.read_text().strip()
        with tempfile.TemporaryDirectory() as cwd:
            for folder in (SKILL, claude):
                self.assertTrue((folder / "SKILL.md").samefile(SKILL / "SKILL.md"))
                entry = folder / "scripts" / "ase.py"
                result = subprocess.check_output(
                    [sys.executable, str(entry), "--guide", "retime"], cwd=cwd, text=True)
                self.assertIn("stage.retime(args)", result)
                self.assertNotIn("stage.tween", result)

    def test_blank_canvas(self):
        client = runpy.run_path(str(CLIENT))
        with patch("subprocess.Popen") as start:
            for size in ("", "1", "0x20", "20x-5", "32.5x20", "99999x1", "20000x20000"):
                with self.assertRaises(ValueError):
                    client["launch"](None, 1, size)
            with self.assertRaises(ValueError):
                client["launch"]("existing.aseprite", 1, "32x32")
            start.assert_not_called()

            def started(command, **kwargs):
                directory = Path(kwargs["env"]["ASEPRITE_AGENT_LAUNCH"])
                (directory / "start").rename(directory / "ready")

            start.side_effect = started
            directory = client["launch"](None, 1, "32x16")
            directory.rmdir()
            args = start.call_args.args[0]
            self.assertIn("width=32", args)
            self.assertIn("height=16", args)
            self.assertTrue(Path(args[args.index("--script") + 1]).is_file())


class Scripts(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.library = Path(folder.name) / "scripts"
        env = patch.dict(os.environ, ASEPRITE_AGENT_SCRIPTS=str(self.library))
        env.start()
        self.addCleanup(env.stop)

    def cli(self, *args, body=b"", ok=True):
        result = subprocess.run([sys.executable, str(CLIENT), *args], input=body,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.assertEqual(result.returncode, 0 if ok else 1, result.stderr or result.stdout)
        reply = json.loads(result.stdout)
        self.assertEqual(reply["ok"], ok)
        return reply

    def test_library(self):
        self.assertEqual(self.cli("--list-scripts")["scripts"], [])
        program = 'return args.name.." café"'
        self.cli("--save-script", "say-hi", body=program.encode())
        source = self.library.parent / "source.lua"
        source.write_bytes(b"return 'hello'")
        self.cli("--save-script", "hello", str(source))
        self.cli("--save-script", "say-hi", body=b"oops", ok=False)
        self.assertEqual(self.cli("--show-script", "say-hi")["program"], program)
        self.assertEqual(self.cli("--list-scripts")["scripts"], ["hello", "say-hi"])
        resolve = runpy.run_path(str(CLIENT))["resolve_script"]
        request = dict(op="run", script="say-hi", args={"name": "A"}, inspect=True)
        self.assertEqual(resolve(request), dict(op="run", program=program,
                                                args={"name": "A"}, inspect=True))
        self.assertEqual(request["script"], "say-hi")
        with self.assertRaises(ValueError):
            resolve(dict(request, program=""))
        with self.assertRaises(ValueError):
            resolve(dict(request, op="apply"))
        self.cli("--remove-script", "say-hi")
        self.cli("--show-script", "say-hi", ok=False)

    def test_boundaries(self):
        for name in ("../bad", ".hidden", "a/b", "a" * 65):
            self.cli("--save-script", name, body=b"return", ok=False)
        for body in (b"", b"x" * 16385, b"\xff", b"\x00"):
            self.cli("--save-script", "invalid", body=body, ok=False)
        self.cli("--save-script", "limit", body=b"x" * 16384)
        if os.name != "nt":
            (self.library / "link.lua").symlink_to(self.library / "limit.lua")
            self.cli("--show-script", "link", ok=False)
            self.cli("--remove-script", "link", ok=False)
        self.assertEqual(self.cli("--list-scripts")["scripts"], ["limit"])


if __name__ == "__main__":
    unittest.main()
