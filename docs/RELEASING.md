# Releasing Hmunmawi

A public build must open on any Mac without a warning. That needs Apple's **Developer ID Application** certificate,
the hardened runtime, Apple's notary check and a stapled ticket. `scripts/release.sh` does all of it.

## One-time setup (the account holder)

1. **Developer ID Application certificate.** Xcode → Settings → Accounts → your team → *Manage Certificates…* →
   **+** → *Developer ID Application*. (Only the Account Holder, or an Admin allowed by them, can create one.) It goes
   into your login keychain; `security find-identity -v -p codesigning` then lists it.
2. **Notary credentials**, one of:
   - an App Store Connect **team** API key with the *Developer* role or higher:
     `NOTARY_KEY=~/path/AuthKey_ABC.p8 NOTARY_KEY_ID=ABC NOTARY_ISSUER=<issuer uuid>`, or `NOTARY_ASC_CONFIG=<config.toml>`
     with `issuer_id`, `key_id` and `private_key_path`;
   - or a saved profile: `xcrun notarytool store-credentials hmunmawi-notary` (then `NOTARY_PROFILE=hmunmawi-notary`).

## Each release

Before tagging, tick the docs checklist: Every docs, README, release-note or GitHub description update must check and keep the full capability list in sync (Apple apps, websites and search, social: YouTube Shorts, Instagram Reels and carousels, Reddit, Discord, X; publishing; crashes; money and offer codes; alerts; AI limits; autopilot with approval). Never under-sell or drop a capability; verify claims against the code. The single canonical list is [docs/CAPABILITIES.md](CAPABILITIES.md); other docs point to it, including [PRIVATE-WORKSPACE.md](PRIVATE-WORKSPACE.md) and the AGENTS.md starter inside it. The release notes and the GitHub release description must not drop any capability either.

Every change, including a version bump, lands on `main` only through a signed-off pull request. Use `git commit -s`.
When the pull request is ready:

```sh
scripts/merge-pr.sh <pr-number>
```

That helper checks every commit has a `Signed-off-by` line, waits until the required checks are green (App, Worker,
and Sign-off; CodeQL is not required), and squash-merges. A maintainer can add a check of their own that lives outside
this repository: `git config hmunmawi.publicCheck /path/to/check`. `merge-pr.sh` and `publish-release.sh` then run it
through `scripts/public-check.sh` and stop when it fails or is missing; without the setting nothing changes. Then, on the
updated `main`:

```sh
# bump CFBundleShortVersionString / CFBundleVersion in Resources/Info.plist, update CHANGELOG.md, add the version's
# user-facing notes at the top of Resources/WhatsNew.json (in the pull request, before merge-pr.sh), then:
NOTARY_PROFILE=hmunmawi-notary scripts/release.sh
```

It builds the `release` configuration as a **public** flavour (no owner extras, no Keychain-prompt watcher),
signs every helper and the app with the Developer ID certificate, hardened runtime and secure timestamp, sends the
zip to Apple (`notarytool submit --wait`), staples the ticket, validates it, runs `spctl --assess` and leaves
`build/Hmunmawi-<version>.zip` ready to upload.

If no Developer ID certificate exists the script stops (exit 3) and says which step above is missing. It never makes
a certificate itself.

**Signature gate.** `release.sh` (after building) and `publish-release.sh` (before pushing) run
`scripts/check-designated-requirement.sh`, which compares `codesign -d -r-` of the new build with the newest earlier
GitHub release (downloaded with `gh`) and **fails on any difference**. macOS ties Full Disk Access, Files & Folders,
Calendars, Accessibility, Automation and Keychain "Always Allow" to that requirement, so a different one makes every user
re-grant everything after updating. There is no override: fix the signing identity instead. Check by hand:
`scripts/check-designated-requirement.sh build/Hmunmawi-<version>.zip [previous.zip|previous.app|requirement.txt]`.

**Mac test before publish (permanent, Hmunmawi-only, every agent).** After `release.sh` and **before**
`publish-release.sh`, install the exact final signed and notarized build on the coordinating Mac (the zip or
`build/release/Hmunmawi.app` that `release.sh` just produced — not a debug or owner build) and test it thoroughly.
Click through every changed page, popover and sheet via Accessibility; check layout, truncation, overlaps and
wording; check that values on screen match source data; confirm What's New, no errors or crashes in the logs,
connections green, and `swift test` passing. Capture screenshots and write a signed-off record at
`build/mac-test-<version>.record` (template: `scripts/mac-test-record.template`) with this zip's `sha256`,
version and build, and every check set to `pass`. `scripts/check-mac-test-record.sh` and `publish-release.sh`
refuse unless that record exists and matches this zip. There is no override. On any failure, fix and rerun the
full test; do not publish. This rule is Hmunmawi-project-specific and must be followed by every LLM agent
(Claude, Cursor, Codex, Grok and others).

Then publish with `scripts/publish-release.sh <version>`. It does not add commits to `main`. It checks that local
`main` matches `origin/main`, runs the signature gate again, requires the Mac test record above, waits for the
**CI** workflow on that commit to pass, and only then tags `v<version>` and publishes the GitHub release with the
zip and `appcast.xml` (notes from the matching CHANGELOG.md section). If the Mac test record is missing or does
not match this zip, or CI fails or never starts, nothing is tagged or published. Never tag or run
`gh release create` by hand before CI is green. CodeQL runs separately and slowly; check its alerts after.

A linked GitHub Discussion in **Announcements** is opened automatically for a minor or major release (`x.y.0`)
and for a patch whose CHANGELOG section has an `**Added**` heading, but only when no Announcement was posted in
the last 48 hours. Fix-only patches stay on the Releases tab and the Sparkle feed. Pass `--announce` or
`--no-announce` to override. If the Discussions lookup fails, the release is still published and the Announcement
is skipped. The decision is made by `scripts/release-announce.py` (see `Tests/test_release_announce.py`).

**Release notes, two layers (layman first, technical below).**
- `Resources/WhatsNew.json` holds the short in-app / Sparkle updater notes, newest first (`1`-`3` plain-English items per version, each with an optional button: `settings:<pane>` or `page:<today|apps|log|automations>`). `release.sh` stops before building when empty, `release-notes.py` embeds them in `appcast.xml`, and `WhatsNewFileTests` checks them on every PR.
- `CHANGELOG.md` feeds **GitHub Releases** (`scripts/publish-release.sh` -> `gh release create`). Every new release section in `CHANGELOG.md` must include **both**:
  1. **`**In plain English**`**: `1`-`3` short bullets written for any indie maker (no Swift class/method/file names), explaining the real-world outcome and matching `WhatsNew.json`.
  2. **`**Added**` / `**Fixed**`**: exact developer/technical notes underneath (keep the `**Added**` heading format intact so `scripts/release-announce.py` detects feature patches vs fix-only patches automatically).

### The release checklist

Copy this into the pull request. Every box is checked by whoever releases, with the evidence beside it.

**Before the merge**
- [ ] `swift test` passes (both suites). Tests use made-up handles, ids and numbers; the diff has no real personal data.
- [ ] **Docs follow the code, in the same pull request:** [README](../README.md), [Quickstart](QUICKSTART.md) and [Agent setup](AGENT-SETUP.md) for anything a new user meets; [the Guide](GUIDE.md) for every changed page, card or setting; [hm commands](HM-COMMANDS.md) for a new or changed command; [Routines](ROUTINES.md), [Capabilities](CAPABILITIES.md) and the X pages ([setup](X-SETUP.md), [unfollows](X-UNFOLLOWS.md), [technical](X-TECHNICAL.md)) where they apply. Doc pictures are retaken only at milestones; add vector diagrams (`docs/images/design/`) instead.
- [ ] `Resources/Info.plist` version and build, `CHANGELOG.md` (**In plain English** + **Added** / **Fixed**) and `Resources/WhatsNew.json` are in the pull request.
- [ ] Every commit has `Signed-off-by` and no tool or assistant trace.

**After `release.sh`, on the installed build** (the exact zip, not a debug or repo copy)
- [ ] Version and build match, one instance runs, `codesign --verify --deep --strict` and `spctl --assess` pass, the binary is byte-identical to the zip's.
- [ ] The **What's new** card shows this version's notes with working buttons.
- [ ] **Every changed screen** is opened and looked at: layout, wording, empty and error states, and values against their source (not only that it renders).
- [ ] **Anything that acts on an outside account** (an unfollow, a send, a write) is tested end to end on one account you chose, then put back as it was; the test never leaves a job switched on.
- [ ] **Safari tab check:** count the tabs on x.com, Zoho and your other automation sites before and after every job you exercised. They must be unchanged. A leftover tab is a bug.
- [ ] The app's log has no crash or error since launch; `hm doctor` is ready; connections are green.
- [ ] A bug found here is fixed in a new pull request, the build is redone, and the changed part is checked again. Nothing is published until the final build has been through the whole list.
- [ ] Scheduled runs (the 4-a-day refresh, the X read, and so on) are the only thing allowed to wait for their own clock; anything that can be triggered by hand is triggered and checked now.

**Publish**
- [ ] `build/mac-test-<version>.record` is written for this zip (`scripts/check-mac-test-record.sh` passes), then `scripts/publish-release.sh <version>`.
- [ ] The release page shows the zip and `appcast.xml`; CodeQL alerts are checked.

**After the release**
- [ ] The merged branch, its worktree and its remote branch are removed.
- [ ] Notes that other systems read (the hub's `STATE.md`, the automation map, and the bot's instructions when a job moves) are updated, and a job that was replaced is removed in the same session, with a dated backup if it was risky.

### The release gate, as a picture

In plain words:

1. The change (version, notes, code) is merged with `scripts/merge-pr.sh` only when sign-off and the required checks
   are green. `main` is never pushed to directly.
2. `release.sh` builds, signs with Developer ID and gets Apple's notary ticket.
3. The signature gate compares the new build's signing requirement with the previous release. Any difference stops
   the release, so an update never asks users for permissions or keys again.
4. Install that exact signed build on the coordinating Mac and test it thoroughly. Write `build/mac-test-<version>.record`.
5. `publish-release.sh` runs the signature gate again, requires the Mac test record for this zip, confirms `main`
   matches the origin, and waits for CI on that commit.
6. Only when the Mac test record matches and CI is green is the tag made and the GitHub release published with the
   zip and `appcast.xml`.
7. Users' copies find the update through the signed appcast and install it after asking.

```mermaid
flowchart TD
    M["merge-pr.sh: sign-off and required checks green, squash-merge"] --> W
    W{"Notes for this version in WhatsNew.json?"} -->|no| WS["Stop before building"]
    W -->|yes| B["release.sh: build, sign, notarize"]
    B --> G{"Same signing requirement as last release?"}
    G -->|no| S["Stop: fix the signing identity"]
    G -->|yes| F["Feed: notes embedded, checked not empty"]
    F --> I["Install exact signed build on the coordinating Mac and test thoroughly"]
    I --> T{"Mac test record signed off and matches this zip?"}
    T -->|no| X["Stop: fix, rerun the full test, do not publish"]
    T -->|yes| P["publish-release.sh: gates again, main already on origin"]
    P --> C{"CI green on main?"}
    C -->|no| N["Nothing tagged or published"]
    C -->|yes| R["Tag and GitHub release with appcast"]
    R --> U["Users see the notes, update after asking"]
    U --> Q["Today: What's new card once"]
```

## Installing the public build on the coordinating Mac

After `release.sh` and **before** `publish-release.sh`, replace the single copy at `/Applications/Hmunmawi.app` with that exact signed build (quit any build or repo copy first; leave no leftover backup). Do this without asking the owner to click anything. Only after the thorough Mac test and a matching signed-off record may you publish.

Quitting a running copy that has routines on shows an in-app confirmation ("Quit Hmunmawi? N routines stop until Hmunmawi opens again"). A plain `osascript`/`tell application "Hmunmawi" to quit` blocks on that dialog and then times out — do not use it and wait. Instead:

```sh
# Needs Accessibility for the Terminal you run this from (same as the Allow-prompt helper).
swift scripts/uitest/allow-prompts.swift --quit
# Wait until /Applications/Hmunmawi.app/Contents/MacOS/Hmunmawi is gone, then:
rm -rf /Applications/Hmunmawi.app
ditto build/release/Hmunmawi.app /Applications/Hmunmawi.app
open /Applications/Hmunmawi.app
swift scripts/uitest/allow-prompts.swift
```

`--quit` asks the running app to terminate and, if that confirmation is up, presses **Quit** itself via Accessibility (the same path that presses **Allow** on Documents-folder prompts). It never clicks Cancel, and it does not touch password or Keychain prompts. Then confirm one instance is running the new version (CFBundleShortVersionString and CFBundleVersion match the zip), add-ons/routines are up, and any stale LaunchAgent whose program was missing is gone.

Then run the thorough Mac test described above. Copy `scripts/mac-test-record.template` to `build/mac-test-<version>.record`, fill `version`, `build`, `zip_sha256` (`shasum -a 256 build/Hmunmawi-<version>.zip`) and `tested_at`, keep every check at `pass` only when it actually passed, and leave the `Signed-off-by` line. `scripts/check-mac-test-record.sh <version> build/Hmunmawi-<version>.zip` must exit 0 before you publish.

## Owner builds


Your own Mac's builds (`scripts/make-app.sh`) keep the Apple Development signature so saved Keychain keys keep working
across rebuilds, and, with the git-ignored marker `scripts/.owner-build`, include the owner-only Keychain-prompt
watcher. `HM_FLAVOR=public`, and `scripts/release.sh` always, leave that watcher out, so public releases never contain it. Owner extras in the app itself come from `owner.json` in the app's data folder (see `OwnerConfig`); everyone else's extras come from Settings → General → Your extras or the workspace file `config/hmunmawi-extras.json` (see `Extras`), which need no special build. The watcher row in Your extras reads "Not in this build" in a public release.

## Keychain names after a bundle id change

Saved keys live under the Keychain service `io.github.priyevsingh.Hmunmawi.keys.v2`, trusted by the app's designated
requirement (bundle id + certificate). A Developer ID build has a different certificate, so it cannot read items
saved by a development build without a prompt: a first public build starts with empty keys, which is right for new
users. Never rename the service or bundle id for an existing install without adding the old name to
`LegacySecretMigrator.legacyServices`.

## Testing a fresh install

`scripts/fresh-copy.sh build/Hmunmawi.app --reset --launch` runs a sealed-off copy (own bundle id, own data folder,
keys in memory only). `scripts/launch_smoke.sh` does the same for a 60-second crash check. Neither touches your real
app, Keychain, preferences, database or live stream.

A fresh copy always opens with the setup sheet. Press **Skip for now** before testing anything else; otherwise you are
testing pages behind it.

`python3 scripts/uitest/run.py` does this by itself: it launches a sealed copy, skips setup, visits every page in every
project, opens the big cards, presses the safe buttons, and fails on a crash, an empty or stuck page, a total that
doesn't match the stored sample data, or a speed limit passed. Run it on a release build before each release, with the
screen unlocked and no build running (a busy Mac makes the timings wrong).

## Signing and saved keys

- Saved keys are Keychain items whose access list trusts the app's **designated requirement**: its bundle id,
  Apple's anchor and the leaf certificate's name. Any build signed with the same certificate name reads them with no
  prompt; a renewed certificate keeps the name, so it keeps working. Ad-hoc signing or a different certificate does
  not.
- `scripts/make-app.sh` signs with `SIGN_ID`, else the identity pinned in `scripts/.sign-id` (git-ignored), else
  your only Apple Development certificate. It stops if the pinned identity isn't in the keychain, warns loudly on
  ad-hoc, and prints the certificate name it used. Never sign "just once" with another certificate: keys saved by
  that build are unreadable to normal builds.
- Check keys with `Hmunmawi --verify-secrets` (ok/fail only, never values; a connection satisfied by another
  credential, such as YouTube's Google sign-in, counts as ok) and copy them forward after a certificate change with
  `--rebind-secrets`. At every launch the app also re-imports keys from their saved files in the background and
  re-saves keys it can't read in a fresh Keychain item, so a changed certificate recovers on its own.
- Don't change `KeychainSecretStore.service`. If you ever must, add the old name to
  `LegacySecretMigrator.legacyServices` so the next launch copies keys forward. (The data protection keychain, which
  needs no access list, requires a provisioning profile; see SECURITY.md "Keychain: why there is never a password
  box".)

## Thanking new Wall of Apps entries

For the release notes, print a welcome line for every app that joined since the last release:

```sh
python3 scripts/wall-of-apps.py --since 2026-11-14   # the previous release's date
```

## Repository settings

`scripts/github-settings.sh` applies the repository's GitHub settings with the `gh` CLI: squash merges only, auto-merge
allowed, merged branches deleted, sign-off required on web edits, only GitHub's own Actions with a read-only token,
Dependabot alerts and security updates, and, for a public repository, approval before outside contributors' workflows
run, secret scanning with push protection, private vulnerability reporting, CodeQL code scanning, and rulesets that
protect `main` and the `v*` release tags. `main` requires a pull request, the App / Worker / Sign-off checks to be
green and the branch to be up to date, squash merges only, and no force pushes or deletion (no bypass, no required
approving reviews, so a solo maintainer can still merge). The Wall of Apps rebuild opens a follow-up pull request
and enables auto-merge instead of pushing to `main` (a personal repository cannot let the Actions app bypass a
"require pull request" rule). Release tags cannot be moved or deleted; only the maintainer can bypass that, to
publish releases. Outside contributors cannot push at all; they fork and open a pull request. Run the script after
creating the repository and again after making it public; it says which settings it applied and which aren't
available yet. After changing the ruleset, confirm with `gh api repos/priyevsingh/hmunmawi/rulesets`.
