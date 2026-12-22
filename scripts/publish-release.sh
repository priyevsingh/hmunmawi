#!/bin/bash
# publish-release.sh <version> [--announce|--no-announce] — wait for CI on main, then tag and publish.
# Order: merge the release change with scripts/merge-pr.sh (sign-off + required checks green),
# then scripts/release.sh, then install that exact signed build on the coordinating Mac and
# test it thoroughly (docs/RELEASING.md: Mac test before publish). This script refuses unless
# build/mac-test-<version>.record is signed off and matches this zip's sha256, version and
# build; there is no override. Only then does this script tag and publish. It does not add
# commits to main (main only moves through squash-merged pull requests).
# Nothing is tagged or published unless the CI workflow on origin/main succeeds.
# After CI is green, a GitHub Release is created from the matching CHANGELOG.md section.
# A linked Announcements discussion is opened for a minor or major release (patch 0) and
# for a feature patch (**Added**) when no Announcement was posted in the last 48 hours.
# --announce / --no-announce override that. A failed Discussions check never blocks the release.
set -euo pipefail

usage() { echo "usage: scripts/publish-release.sh <version> [--announce|--no-announce]" >&2; exit 2; }
VERSION=""
ANNOUNCE_FLAG=""
for arg in "$@"; do
  case "$arg" in
    --announce)
      if [ -n "$ANNOUNCE_FLAG" ] && [ "$ANNOUNCE_FLAG" != --announce ]; then usage; fi
      ANNOUNCE_FLAG="--announce"
      ;;
    --no-announce)
      if [ -n "$ANNOUNCE_FLAG" ] && [ "$ANNOUNCE_FLAG" != --no-announce ]; then usage; fi
      ANNOUNCE_FLAG="--no-announce"
      ;;
    --help|-h) usage ;;
    -*)
      echo "publish-release: unknown option: $arg" >&2
      usage
      ;;
    *)
      [ -z "$VERSION" ] || usage
      VERSION="$arg"
      ;;
  esac
done
[ -n "$VERSION" ] || usage

cd "$(dirname "$0")/.."
ZIP="build/Hmunmawi-$VERSION.zip"
[[ -f "$ZIP" ]] || { echo "Missing $ZIP: run scripts/release.sh first" >&2; exit 2; }
[[ -z "$(git status --porcelain)" ]] || { echo "Working tree not clean" >&2; exit 2; }
[[ "$(git branch --show-current)" == main ]] || { echo "Not on main" >&2; exit 2; }
git fetch -q origin main
# Refuse to push new commits: main is updated only by merging a pull request.
if [ "$(git rev-parse HEAD)" != "$(git rev-parse origin/main)" ]; then
  echo "publish-release: local main and origin/main differ. Merge your change with scripts/merge-pr.sh, then pull, then run this again. Do not push commits to main." >&2
  exit 2
fi
NOTES="$(awk -v v="$VERSION" 'index($0,"## "v)==1{f=1;next} f&&/^## /{exit} f' CHANGELOG.md)"
[[ -n "${NOTES//[[:space:]]/}" ]] || { echo "No CHANGELOG.md section for $VERSION" >&2; exit 2; }

# The zip about to be published must be signed with the same designated requirement as the previous release.
scripts/check-designated-requirement.sh "$ZIP" || { echo "Signature differs from the previous release; not publishing" >&2; exit 4; }

# Permanent Hmunmawi gate: the exact signed build must have been installed and thoroughly
# tested on the coordinating Mac. No override.
scripts/check-mac-test-record.sh "$VERSION" "$ZIP" || { echo "publish-release: Mac test record missing or does not match this zip; not publishing (docs/RELEASING.md)" >&2; exit 5; }

# Optional maintainer's check (off unless this clone sets hmunmawi.publicCheck; see scripts/public-check.sh).
scripts/public-check.sh release "$VERSION" "$ZIP" || { echo "publish-release: scripts/public-check.sh did not pass; not publishing" >&2; exit 6; }

git push origin main
SHA="$(git rev-parse HEAD)"
echo "Waiting for CI on $SHA..."
RUN=""
for _ in $(seq 1 60); do
  RUN="$(gh run list --workflow ci.yml --commit "$SHA" --json databaseId -q '.[0].databaseId' 2>/dev/null || true)"
  [[ -n "$RUN" ]] && break
  sleep 10
done
[[ -n "$RUN" ]] || { echo "CI run for $SHA never started; not publishing" >&2; exit 3; }
if ! gh run watch "$RUN" --exit-status >/dev/null; then
  echo "CI failed on $SHA (run $RUN); not tagging or publishing" >&2; exit 3
fi
echo "CI passed (run $RUN)."

git tag -a "v$VERSION" -m "Hmunmawi $VERSION" "$SHA"
git push origin "v$VERSION"
ASSETS=("$ZIP")
[[ -f build/feed/appcast.xml ]] && ASSETS+=(build/feed/appcast.xml)

NOTES_FILE="$(mktemp)"
trap 'rm -f "$NOTES_FILE"' EXIT
printf '%s\n' "$NOTES" > "$NOTES_FILE"
DECIDE_ARGS=(python3 scripts/release-announce.py decide "$VERSION" --notes-file "$NOTES_FILE")
[[ -n "$ANNOUNCE_FLAG" ]] && DECIDE_ARGS+=("$ANNOUNCE_FLAG")
set +e
DECISION="$("${DECIDE_ARGS[@]}")"
decide_status=$?
set -e
if [ "$decide_status" -ne 0 ] || [[ "$DECISION" != $'announce	'* && "$DECISION" != $'skip	'* ]]; then
  echo "publish-release: announcement helper returned unexpected output; skipping Announcement so the release can proceed." >&2
  DECISION=$'skip	skipped: cooldown check unavailable'
fi
ACTION="${DECISION%%$'\t'*}"
REASON="${DECISION#*$'\t'}"
if [ "$ACTION" = announce ]; then
  echo "publish-release: will create an Announcement ($REASON)."
else
  echo "publish-release: will not create an Announcement ($REASON)."
fi

CREATE=(gh release create "v$VERSION" "${ASSETS[@]}" --title "Hmunmawi $VERSION" --notes "$NOTES" --verify-tag)
if [ "$ACTION" = announce ]; then
  CREATE+=(--discussion-category "Announcements")
fi
"${CREATE[@]}"
echo "Published v$VERSION. CodeQL runs separately; check: gh run list --workflow codeql"
