#!/usr/bin/env python3
"""Decide whether a GitHub release should open a Discussions Announcement.

Used by scripts/publish-release.sh. Decision rules are pure and unit-testable
without network calls; the live lookup is a separate, fail-safe step.

  scripts/release-announce.py decide <version> [--announce|--no-announce]
      [--notes-file PATH] [--last-created-at ISO8601|none|error] [--now ISO8601]
      Prints "announce<TAB>reason" or "skip<TAB>reason" and exits 0. A failed
      or missing cooldown lookup never raises: it skips the Announcement.

  scripts/release-announce.py last-created-at
      Read-only GraphQL lookup of the latest Announcements discussion. Prints
      an ISO-8601 timestamp, "none", or "error" and exits 0.
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

COOLDOWN = timedelta(hours=48)
CATEGORY_SLUG = "announcements"
REPO_NAME_RE = re.compile(r"^[A-Za-z0-9._-]+$")

REASON_FORCE = "forced by --announce"
REASON_NO_ANNOUNCE = "skipped by --no-announce"
REASON_MAJOR = "major release"
REASON_MINOR = "minor release"
REASON_FEATURE = "feature patch (>48h since last announcement)"
REASON_COOLDOWN = "skipped: cooldown"
REASON_FIXES = "skipped: patch fixes only"
REASON_UNAVAILABLE = "skipped: cooldown check unavailable"

QUERY_CATEGORY = """
query($owner: String!, $name: String!, $slug: String!) {
  repository(owner: $owner, name: $name) {
    discussionCategory(slug: $slug) {
      id
    }
  }
}
""".strip()

QUERY_LATEST = """
query($owner: String!, $name: String!, $categoryId: ID!) {
  repository(owner: $owner, name: $name) {
    discussions(first: 1, categoryId: $categoryId, orderBy: {field: CREATED_AT, direction: DESC}) {
      nodes { createdAt }
    }
  }
}
""".strip()


def parse_version(version: str) -> tuple[int, int, int] | None:
    if not re.fullmatch(r"\d+\.\d+\.\d+", version or ""):
        return None
    major, minor, patch = (int(p) for p in version.split("."))
    return major, minor, patch


def has_added_heading(notes: str) -> bool:
    """True only when notes contain a Keep-a-Changelog '**Added**' heading line."""
    return any(line.strip() == "**Added**" for line in (notes or "").splitlines())


def parse_time(value: str) -> datetime | None:
    text = (value or "").strip()
    if not text:
        return None
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    try:
        parsed = datetime.fromisoformat(text)
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed.astimezone(timezone.utc)


def decide(
    version: str,
    notes: str,
    *,
    force_announce: bool = False,
    force_skip: bool = False,
    last_created_at: str | None = None,
    now: datetime | None = None,
) -> tuple[bool, str]:
    """Return (should_announce, reason). last_created_at is 'none', 'error', an ISO timestamp, or None (caller must fetch)."""
    if force_announce and force_skip:
        raise ValueError("pass only one of --announce or --no-announce")
    if force_skip:
        return False, REASON_NO_ANNOUNCE
    if force_announce:
        return True, REASON_FORCE

    parsed = parse_version(version)
    if parsed is None:
        return False, REASON_UNAVAILABLE
    _, minor, patch = parsed
    if patch == 0:
        return True, REASON_MAJOR if minor == 0 else REASON_MINOR
    if not has_added_heading(notes):
        return False, REASON_FIXES

    # Feature patch: announce only when the last Announcement is older than 48 hours, or none exists.
    if last_created_at is None:
        return False, REASON_UNAVAILABLE
    token = last_created_at.strip().lower()
    if token in {"error", "unavailable", ""}:
        return False, REASON_UNAVAILABLE
    if token == "none":
        return True, REASON_FEATURE
    created = parse_time(last_created_at)
    if created is None:
        return False, REASON_UNAVAILABLE
    moment = now or datetime.now(timezone.utc)
    if moment - created >= COOLDOWN:
        return True, REASON_FEATURE
    return False, REASON_COOLDOWN


def _gh_graphql(query: str, **variables: str) -> dict | None:
    cmd = ["gh", "api", "graphql", "-f", f"query={query}"]
    for key, value in variables.items():
        if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key):
            print("release-announce: rejected unexpected GraphQL variable name", file=sys.stderr)
            return None
        cmd.extend(["-f", f"{key}={value}"])
    try:
        result = subprocess.run(cmd, check=False, capture_output=True, text=True, timeout=30)
    except (OSError, subprocess.TimeoutExpired) as exc:
        print(f"release-announce: GraphQL lookup failed ({exc})", file=sys.stderr)
        return None
    if result.returncode != 0:
        err = (result.stderr or result.stdout or "gh api graphql failed").strip().splitlines()
        print(f"release-announce: GraphQL lookup failed ({err[0] if err else 'unknown error'})", file=sys.stderr)
        return None
    try:
        payload = json.loads(result.stdout)
    except json.JSONDecodeError:
        print("release-announce: GraphQL lookup returned unexpected output", file=sys.stderr)
        return None
    if not isinstance(payload, dict) or "data" not in payload or payload.get("errors"):
        print("release-announce: GraphQL lookup returned unexpected output", file=sys.stderr)
        return None
    return payload["data"]


def repo_owner_and_name() -> tuple[str, str] | None:
    try:
        result = subprocess.run(
            ["gh", "repo", "view", "--json", "owner,name"],
            check=False,
            capture_output=True,
            text=True,
            timeout=20,
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        print(f"release-announce: could not read repository identity ({exc})", file=sys.stderr)
        return None
    if result.returncode != 0:
        print("release-announce: could not read repository identity", file=sys.stderr)
        return None
    try:
        data = json.loads(result.stdout)
        name = data["name"]
        owner = data["owner"]["login"] if isinstance(data.get("owner"), dict) else data["owner"]
    except (json.JSONDecodeError, KeyError, TypeError):
        print("release-announce: could not read repository identity", file=sys.stderr)
        return None
    if not (isinstance(owner, str) and isinstance(name, str) and REPO_NAME_RE.fullmatch(owner) and REPO_NAME_RE.fullmatch(name)):
        print("release-announce: repository identity was not a safe owner/name pair", file=sys.stderr)
        return None
    return owner, name


def fetch_last_created_at() -> str:
    """Return an ISO timestamp, 'none' (no posts yet), or 'error' (lookup failed). Never raises."""
    repo = repo_owner_and_name()
    if repo is None:
        return "error"
    owner, name = repo
    data = _gh_graphql(QUERY_CATEGORY, owner=owner, name=name, slug=CATEGORY_SLUG)
    if data is None:
        return "error"
    category = (data.get("repository") or {}).get("discussionCategory") if isinstance(data, dict) else None
    if not category or not category.get("id"):
        print("release-announce: Announcements category not found; skipping Announcement", file=sys.stderr)
        return "error"
    category_id = str(category["id"])
    if not re.fullmatch(r"[A-Za-z0-9_=-]+", category_id):
        print("release-announce: Announcements category id was not a safe GraphQL identifier; skipping Announcement", file=sys.stderr)
        return "error"
    latest = _gh_graphql(QUERY_LATEST, owner=owner, name=name, categoryId=category_id)
    if latest is None:
        return "error"
    try:
        nodes = latest["repository"]["discussions"]["nodes"]
    except (KeyError, TypeError):
        print("release-announce: GraphQL lookup returned unexpected output", file=sys.stderr)
        return "error"
    if not nodes:
        return "none"
    created = nodes[0].get("createdAt") if isinstance(nodes[0], dict) else None
    if not created or parse_time(str(created)) is None:
        print("release-announce: GraphQL lookup returned an unreadable timestamp", file=sys.stderr)
        return "error"
    return str(created)


def decide_for_release(
    version: str,
    notes: str,
    *,
    force_announce: bool = False,
    force_skip: bool = False,
    last_created_at: str | None = None,
    now: datetime | None = None,
    fetch=fetch_last_created_at,
) -> tuple[bool, str]:
    """Like decide(), but fetches the last Announcement when a feature patch needs it."""
    if force_announce or force_skip:
        return decide(
            version,
            notes,
            force_announce=force_announce,
            force_skip=force_skip,
            last_created_at=last_created_at,
            now=now,
        )
    parsed = parse_version(version)
    if parsed is not None and parsed[2] > 0 and has_added_heading(notes) and last_created_at is None:
        last_created_at = fetch()
    return decide(
        version,
        notes,
        force_announce=force_announce,
        force_skip=force_skip,
        last_created_at=last_created_at,
        now=now,
    )


def _read_notes(path: str | None) -> str:
    if not path:
        return ""
    return Path(path).read_text(encoding="utf-8")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)

    decide_p = sub.add_parser("decide", help="print announce/skip and a reason")
    decide_p.add_argument("version")
    flags = decide_p.add_mutually_exclusive_group()
    flags.add_argument("--announce", action="store_true")
    flags.add_argument("--no-announce", action="store_true")
    decide_p.add_argument("--notes-file")
    decide_p.add_argument("--last-created-at")
    decide_p.add_argument("--now")

    sub.add_parser("last-created-at", help="look up the latest Announcements discussion")

    args = parser.parse_args(argv)
    if args.command == "last-created-at":
        print(fetch_last_created_at())
        return 0

    now = parse_time(args.now) if args.now else None
    if args.now and now is None:
        print("release-announce: --now was not a readable timestamp; skipping Announcement", file=sys.stderr)
        print(f"skip\t{REASON_UNAVAILABLE}")
        return 0
    announce, reason = decide_for_release(
        args.version,
        _read_notes(args.notes_file),
        force_announce=args.announce,
        force_skip=args.no_announce,
        last_created_at=args.last_created_at,
        now=now,
    )
    print(f"{'announce' if announce else 'skip'}\t{reason}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:  # fail-safe: never block a release
        print(f"release-announce: {exc}; skipping Announcement", file=sys.stderr)
        print(f"skip\t{REASON_UNAVAILABLE}")
        raise SystemExit(0)
