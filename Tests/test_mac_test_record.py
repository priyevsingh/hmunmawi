"""publish-release.sh must refuse unless a signed-off Mac test record matches the zip."""

from __future__ import annotations

import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts" / "check-mac-test-record.sh"

REQUIRED = """\
launches=pass
version_matches=pass
changed_screens=pass
layout=pass
wording=pass
values_accurate=pass
whats_new=pass
logs_clean=pass
connections_green=pass
swift_tests=pass
"""


def make_zip(dir: Path, version: str, build: str) -> Path:
    app = dir / "Hmunmawi.app" / "Contents"
    app.mkdir(parents=True)
    plist = app / "Info.plist"
    with plist.open("wb") as f:
        plistlib.dump({"CFBundleShortVersionString": version, "CFBundleVersion": build}, f)
    z = dir / f"Hmunmawi-{version}.zip"
    with zipfile.ZipFile(z, "w") as zf:
        zf.write(plist, "Hmunmawi.app/Contents/Info.plist")
    return z


def make_nested_zip(dir: Path, version: str, build: str) -> Path:
    """A zip like the real app: a nested bundle Info.plist is listed first."""
    root = dir / "app"
    app = root / "Hmunmawi.app" / "Contents"
    nested = app / "MacOS" / "Hmunmawi_HmunmawiApp.bundle" / "Contents"
    nested.mkdir(parents=True)
    app.mkdir(parents=True, exist_ok=True)
    with (nested / "Info.plist").open("wb") as f:
        plistlib.dump({"CFBundleShortVersionString": "0.0.0", "CFBundleVersion": "0"}, f)
    with (app / "Info.plist").open("wb") as f:
        plistlib.dump({"CFBundleShortVersionString": version, "CFBundleVersion": build}, f)
    z = dir / f"Hmunmawi-{version}.zip"
    with zipfile.ZipFile(z, "w") as zf:
        zf.write(nested / "Info.plist", "Hmunmawi.app/Contents/MacOS/Hmunmawi_HmunmawiApp.bundle/Contents/Info.plist")
        zf.write(app / "Info.plist", "Hmunmawi.app/Contents/Info.plist")
    return z


def sha256(path: Path) -> str:
    return subprocess.check_output(["shasum", "-a", "256", str(path)], text=True).split()[0]


def record_text(version: str, build: str, sha: str, **overrides) -> str:
    fields = {
        "version": version,
        "build": build,
        "zip_sha256": sha,
        "tested_at": "2026-12-01T12:00:00+05:30",
    }
    fields.update(overrides)
    body = "".join(f"{k}={v}\n" for k, v in fields.items())
    return body + REQUIRED + "\nSigned-off-by: Priye Singh <3119422+priyevsingh@users.noreply.github.com>\n"


class MacTestRecord(unittest.TestCase):
    def run_check(self, version: str, zip_path: Path, record: Path) -> subprocess.CompletedProcess:
        return subprocess.run([str(SCRIPT), version, str(zip_path), str(record)],
                              capture_output=True, text=True)

    def test_matching_signed_off_record_passes(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            z = make_zip(root, "1.7.15", "185")
            rec = root / "mac-test-1.7.15.record"
            rec.write_text(record_text("1.7.15", "185", sha256(z)))
            r = self.run_check("1.7.15", z, rec)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn("ok 1.7.15 build 185", r.stdout)

    def test_app_plist_is_used_when_nested_bundle_is_listed_first(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            z = make_nested_zip(root, "1.7.15", "186")
            rec = root / "mac-test-1.7.15.record"
            rec.write_text(record_text("1.7.15", "186", sha256(z)))
            r = self.run_check("1.7.15", z, rec)
            self.assertEqual(r.returncode, 0, r.stderr + r.stdout)
            self.assertIn("ok 1.7.15 build 186", r.stdout)

    def test_missing_record_fails(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            z = make_zip(root, "1.7.15", "185")
            r = self.run_check("1.7.15", z, root / "missing.record")
            self.assertEqual(r.returncode, 5)
            self.assertIn("no Mac test record", r.stderr)

    def test_wrong_hash_or_failed_check_or_missing_signoff_fails(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            z = make_zip(root, "1.7.15", "185")
            sha = sha256(z)
            rec = root / "r.record"
            rec.write_text(record_text("1.7.15", "185", "0" * 64))
            self.assertEqual(self.run_check("1.7.15", z, rec).returncode, 5)
            rec.write_text(record_text("1.7.15", "185", sha).replace("logs_clean=pass", "logs_clean=fail"))
            self.assertEqual(self.run_check("1.7.15", z, rec).returncode, 5)
            rec.write_text(record_text("1.7.15", "185", sha).replace(
                "Signed-off-by: Priye Singh <3119422+priyevsingh@users.noreply.github.com>\n", ""))
            self.assertEqual(self.run_check("1.7.15", z, rec).returncode, 5)
            rec.write_text(record_text("1.7.15", "184", sha))
            self.assertEqual(self.run_check("1.7.15", z, rec).returncode, 5)


if __name__ == "__main__":
    unittest.main()
