#!/bin/bash
# check-mac-test-record.sh <version> <zip> [record]
# The Mac-test-before-publish gate: refuse unless a signed-off checklist exists for
# this exact version and the sha256 of this zip. No override. See docs/RELEASING.md.
set -euo pipefail

usage() { echo "usage: scripts/check-mac-test-record.sh <version> <zip> [record]" >&2; exit 2; }
VERSION="${1:-}"
ZIP="${2:-}"
[ -n "$VERSION" ] && [ -n "$ZIP" ] || usage
[ -f "$ZIP" ] || { echo "check-mac-test-record: missing zip $ZIP" >&2; exit 2; }

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RECORD="${3:-$ROOT/build/mac-test-$VERSION.record}"

fail() { echo "check-mac-test-record: $1" >&2; exit 5; }

if [ ! -f "$RECORD" ]; then
  echo "check-mac-test-record: no Mac test record at $RECORD" >&2
  echo "Install the exact signed build from $ZIP on the coordinating Mac, test it thoroughly (docs/RELEASING.md: Mac test before publish), write the signed-off record, then retry. publish-release.sh will not publish without it." >&2
  exit 5
fi

ZIP_SHA="$(shasum -a 256 "$ZIP" | awk '{print $1}')"
echo "$ZIP_SHA" | grep -Eq '^[0-9a-f]{64}$' || { echo "check-mac-test-record: could not hash $ZIP" >&2; exit 2; }

# First matching field; comments and blank lines ignored.
field() {
  awk -F= -v k="$1" '
    $0 ~ /^#/ || $0 ~ /^[[:space:]]*$/ { next }
    $1 == k { print substr($0, index($0, "=") + 1); exit }
  ' "$RECORD"
}

SIGNED="$(grep -E '^Signed-off-by:' "$RECORD" | tail -n 1 || true)"
[ -n "$SIGNED" ] || fail "record is missing a Signed-off-by line"
echo "$SIGNED" | grep -q '@' || fail "Signed-off-by must include a name and email"

REC_VER="$(field version)"
REC_BUILD="$(field build)"
REC_SHA="$(field zip_sha256)"
REC_AT="$(field tested_at)"
[ "$REC_VER" = "$VERSION" ] || fail "record version '$REC_VER' does not match $VERSION"
[ "$REC_SHA" = "$ZIP_SHA" ] || fail "record zip_sha256 '$REC_SHA' does not match $ZIP_SHA (this zip). Test this exact build, then rewrite the record."
[ -n "$REC_BUILD" ] || fail "record is missing build= (CFBundleVersion)"
[ -n "$REC_AT" ] || fail "record is missing tested_at="

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
# Prefer the app bundle's own Info.plist. A real zip lists nested bundles
# (Hmunmawi_HmunmawiApp.bundle, Sparkle) first; picking the first
# Contents/Info.plist would read the wrong version. Writing the listing
# to a file also avoids SIGPIPE under `set -o pipefail` when awk exits early.
unzip -l "$ZIP" > "$TMP/zip.list"
PLIST_PATH="$(awk '$NF == "Hmunmawi.app/Contents/Info.plist" { print $NF; exit }' "$TMP/zip.list")"
[ -n "$PLIST_PATH" ] || fail "zip has no Hmunmawi.app/Contents/Info.plist"
unzip -p "$ZIP" "$PLIST_PATH" > "$TMP/Info.plist"
ZIP_VER="$(plutil -extract CFBundleShortVersionString raw "$TMP/Info.plist" 2>/dev/null || true)"
ZIP_BUILD="$(plutil -extract CFBundleVersion raw "$TMP/Info.plist" 2>/dev/null || true)"
[ "$ZIP_VER" = "$VERSION" ] || fail "zip Info.plist version '$ZIP_VER' does not match $VERSION"
[ "$ZIP_BUILD" = "$REC_BUILD" ] || fail "record build '$REC_BUILD' does not match zip CFBundleVersion '$ZIP_BUILD'"

for k in launches version_matches changed_screens layout wording values_accurate whats_new logs_clean connections_green swift_tests; do
  val="$(field "$k")"
  [ "$val" = "pass" ] || fail "check '$k' must be pass (got '$val'). Fix, rerun the full Mac test, and update the record."
done

echo "check-mac-test-record: ok $VERSION build $REC_BUILD $ZIP_SHA"
