# Claude instructions for Hmunmawi

Read [AGENTS.md](AGENTS.md) and [docs/RELEASING.md](docs/RELEASING.md) before changing this repo. The notes here are Hmunmawi-specific and apply to every Claude session.

## Mac test before publish (permanent)

Before publishing ANY Hmunmawi release, install the exact final signed and notarized build from `scripts/release.sh` on the coordinating Mac and test it thoroughly:

- Click through every changed page, popover and sheet via Accessibility.
- Check layout, truncation, overlaps and wording.
- Check that values on screen match source data.
- Confirm What's New, no errors or crashes in the logs, connections green, and `swift test` passing.
- Capture screenshots and record per-check results.

Write a signed-off `build/mac-test-<version>.record` (see `scripts/mac-test-record.template`) bound to that zip's sha256, version and build. `scripts/publish-release.sh` refuses unless that record exists and matches the zip. There is no override. On any failure, fix and rerun the full test; do not publish.

Order: `scripts/merge-pr.sh` → `scripts/release.sh` → install and test on the coordinating Mac → `scripts/publish-release.sh` only if every check passed.

This rule is Hmunmawi-project-specific and applies to every LLM agent (Claude, Cursor, Codex, Grok and others).
