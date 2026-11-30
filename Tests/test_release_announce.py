"""Tests for scripts/release-announce.py (GitHub Discussions Announcement decision)."""
from __future__ import annotations

import importlib.util
import subprocess
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts" / "release-announce.py"

spec = importlib.util.spec_from_file_location("release_announce", SCRIPT)
ra = importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(ra)

NOW = datetime(2026, 11, 30, 12, 0, tzinfo=timezone.utc)
ISO = "%Y-%m-%dT%H:%M:%SZ"


def iso(dt: datetime) -> str:
    return dt.astimezone(timezone.utc).strftime(ISO)


ADDED_NOTES = "**Added**\n- New daily sales alerts.\n"
FIXED_NOTES = "**Fixed**\n- A typo in the update notes.\n**Changed**\n- Wording on the Log page.\n"
BULLET_ONLY = "- Tests & Docs: Added coverage for pinned items.\n"


class HeadingAndVersionTests(unittest.TestCase):
    def test_added_heading_is_a_line_not_a_bullet(self):
        self.assertTrue(ra.has_added_heading(ADDED_NOTES))
        self.assertTrue(ra.has_added_heading("  **Added**  \n- item\n"))
        self.assertFalse(ra.has_added_heading(FIXED_NOTES))
        self.assertFalse(ra.has_added_heading(BULLET_ONLY))
        self.assertFalse(ra.has_added_heading(""))

    def test_version_parse(self):
        self.assertEqual(ra.parse_version("1.8.0"), (1, 8, 0))
        self.assertEqual(ra.parse_version("2.0.0"), (2, 0, 0))
        self.assertEqual(ra.parse_version("1.7.12"), (1, 7, 12))
        self.assertIsNone(ra.parse_version("1.8"))
        self.assertIsNone(ra.parse_version("v1.8.0"))


class DecisionTests(unittest.TestCase):
    def test_minor_and_major_always_announce(self):
        self.assertEqual(ra.decide("1.8.0", FIXED_NOTES), (True, ra.REASON_MINOR))
        self.assertEqual(ra.decide("2.0.0", FIXED_NOTES), (True, ra.REASON_MAJOR))
        self.assertEqual(ra.decide("1.0.0", ""), (True, ra.REASON_MAJOR))

    def test_feature_patch_announces_when_last_is_older_than_48h_or_missing(self):
        older = iso(NOW - timedelta(hours=48))
        self.assertEqual(
            ra.decide("1.7.12", ADDED_NOTES, last_created_at=older, now=NOW),
            (True, ra.REASON_FEATURE),
        )
        self.assertEqual(
            ra.decide("1.7.12", ADDED_NOTES, last_created_at="none", now=NOW),
            (True, ra.REASON_FEATURE),
        )

    def test_feature_patch_skips_during_cooldown(self):
        recent = iso(NOW - timedelta(hours=47, minutes=59))
        self.assertEqual(
            ra.decide("1.7.12", ADDED_NOTES, last_created_at=recent, now=NOW),
            (False, ra.REASON_COOLDOWN),
        )

    def test_fix_only_patch_never_auto_announces(self):
        self.assertEqual(
            ra.decide("1.7.13", FIXED_NOTES, last_created_at="none", now=NOW),
            (False, ra.REASON_FIXES),
        )
        self.assertEqual(
            ra.decide("1.7.13", BULLET_ONLY, last_created_at="none", now=NOW),
            (False, ra.REASON_FIXES),
        )

    def test_announce_override_on_fix_only_patch(self):
        self.assertEqual(
            ra.decide("1.7.13", FIXED_NOTES, force_announce=True),
            (True, ra.REASON_FORCE),
        )

    def test_no_announce_override_on_minor(self):
        self.assertEqual(
            ra.decide("1.8.0", ADDED_NOTES, force_skip=True),
            (False, ra.REASON_NO_ANNOUNCE),
        )

    def test_unavailable_lookup_on_feature_patch_is_fail_safe_skip(self):
        for token in ("error", "unavailable", "", "not-a-date"):
            with self.subTest(token=token):
                self.assertEqual(
                    ra.decide("1.7.12", ADDED_NOTES, last_created_at=token, now=NOW),
                    (False, ra.REASON_UNAVAILABLE),
                )
        self.assertEqual(
            ra.decide("1.7.12", ADDED_NOTES, last_created_at=None, now=NOW),
            (False, ra.REASON_UNAVAILABLE),
        )

    def test_overrides_win_without_a_lookup(self):
        def fail_fetch():
            raise AssertionError("must not look up discussions when an override is set")

        self.assertEqual(
            ra.decide_for_release("1.7.13", FIXED_NOTES, force_announce=True, fetch=fail_fetch),
            (True, ra.REASON_FORCE),
        )
        self.assertEqual(
            ra.decide_for_release("1.8.0", ADDED_NOTES, force_skip=True, fetch=fail_fetch),
            (False, ra.REASON_NO_ANNOUNCE),
        )
        self.assertEqual(
            ra.decide_for_release("1.7.13", FIXED_NOTES, fetch=fail_fetch),
            (False, ra.REASON_FIXES),
        )
        self.assertEqual(
            ra.decide_for_release("1.8.0", ADDED_NOTES, fetch=fail_fetch),
            (True, ra.REASON_MINOR),
        )


class FetchAndCLITests(unittest.TestCase):
    def test_decide_for_release_uses_fetch_only_for_feature_patches(self):
        calls = []

        def fake_fetch():
            calls.append("fetch")
            return "none"

        self.assertEqual(
            ra.decide_for_release("1.7.12", ADDED_NOTES, now=NOW, fetch=fake_fetch),
            (True, ra.REASON_FEATURE),
        )
        self.assertEqual(calls, ["fetch"])

        calls.clear()
        self.assertEqual(
            ra.decide_for_release(
                "1.7.12", ADDED_NOTES, last_created_at="error", now=NOW, fetch=fake_fetch
            ),
            (False, ra.REASON_UNAVAILABLE),
        )
        self.assertEqual(calls, [])

        calls.clear()

        def broken_fetch():
            calls.append("fetch")
            return "error"

        self.assertEqual(
            ra.decide_for_release("1.7.12", ADDED_NOTES, now=NOW, fetch=broken_fetch),
            (False, ra.REASON_UNAVAILABLE),
        )
        self.assertEqual(calls, ["fetch"])

    def test_cli_covers_required_branches(self):
        cases = [
            (["decide", "1.8.0"], "announce", ra.REASON_MINOR),
            (["decide", "2.0.0"], "announce", ra.REASON_MAJOR),
            (
                ["decide", "1.7.12", "--last-created-at", "none", "--now", iso(NOW)],
                "announce",
                ra.REASON_FEATURE,
            ),
            (
                [
                    "decide",
                    "1.7.12",
                    "--last-created-at",
                    iso(NOW - timedelta(hours=12)),
                    "--now",
                    iso(NOW),
                ],
                "skip",
                ra.REASON_COOLDOWN,
            ),
            (["decide", "1.7.13"], "skip", ra.REASON_FIXES),
            (["decide", "1.7.13", "--announce"], "announce", ra.REASON_FORCE),
            (["decide", "1.8.0", "--no-announce"], "skip", ra.REASON_NO_ANNOUNCE),
            (
                ["decide", "1.7.12", "--last-created-at", "error", "--now", iso(NOW)],
                "skip",
                ra.REASON_UNAVAILABLE,
            ),
        ]
        with tempfile.TemporaryDirectory() as tmp:
            added = Path(tmp) / "added.md"
            fixed = Path(tmp) / "fixed.md"
            added.write_text(ADDED_NOTES, encoding="utf-8")
            fixed.write_text(FIXED_NOTES, encoding="utf-8")
            for args, action, reason in cases:
                notes = added if "1.7.12" in args or args[1] in {"1.8.0", "2.0.0"} else fixed
                if args[1] == "1.7.13" and "--announce" not in args:
                    notes = fixed
                cmd = ["python3", str(SCRIPT), *args, "--notes-file", str(notes)]
                result = subprocess.run(cmd, check=False, capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.strip(), f"{action}\t{reason}", args)


if __name__ == "__main__":
    unittest.main()
