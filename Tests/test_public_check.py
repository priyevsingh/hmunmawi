"""scripts/public-check.sh: off without the git setting, and it stops when the check fails or is missing."""

from __future__ import annotations

import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class PublicCheck(unittest.TestCase):
    def setUp(self):
        self.repo = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.repo, ignore_errors=True)
        subprocess.run(["git", "init", "-q", str(self.repo)], check=True)
        (self.repo / "scripts").mkdir()
        shutil.copy(ROOT / "scripts/public-check.sh", self.repo / "scripts/public-check.sh")

    def run_with(self, check=None):
        if check:
            subprocess.run(["git", "-C", str(self.repo), "config", "hmunmawi.publicCheck", check], check=True)
        return subprocess.run([str(self.repo / "scripts/public-check.sh"), "pr", "1", "a", "b"],
                              capture_output=True, text=True)

    def script(self, body):
        p = self.repo / "check"
        p.write_text("#!/bin/bash\n" + body + "\n")
        p.chmod(0o755)
        return str(p)

    def test_off_without_the_setting(self):
        self.assertEqual(self.run_with().returncode, 0)

    def test_passes_and_hands_over_the_arguments(self):
        r = self.run_with(self.script('echo "$@"'))
        self.assertEqual((r.returncode, r.stdout), (0, "pr 1 a b\n"))

    def test_stops_when_the_check_fails_or_is_missing(self):
        self.assertNotEqual(self.run_with(self.script("exit 1")).returncode, 0)
        self.assertNotEqual(self.run_with("/nowhere/check").returncode, 0)


if __name__ == "__main__":
    unittest.main()
