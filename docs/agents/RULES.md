# Ground rules and standing rules

Moved from AGENTS.md; same rules, same force.

## Ground rules

### Docs rule: keep the capability list in sync

Every docs, README, release-note, or GitHub description update must check and keep the full capability list in sync (Apple apps, websites and search, social: YouTube Shorts, Instagram Reels and carousels, Reddit, Discord, X; publishing; crashes; money and offer codes; alerts; AI limits; autopilot with approval). Never under-sell or drop a capability; verify claims against the code. The canonical list is [docs/CAPABILITIES.md](../../docs/CAPABILITIES.md); other docs point to it, including [docs/PRIVATE-WORKSPACE.md](../../docs/PRIVATE-WORKSPACE.md) and its starter `AGENTS.md`.
- Active Sentry issue triage/archival remains outside Hmunmawi in any external workspace or local agent session; Hmunmawi itself keeps Sentry strictly **read-only**.

### Security, privacy & Mac rules

- **No secrets, real data, personal paths, or location details** in code, tests, fixtures, comments, screenshots, or commit messages. Use `example.com`-style names and invented numbers. Keys live only in the macOS Keychain.
- **Every change on its own branch, with clean history before merge.** Never commit straight to `main`. Before merging, the branch's commits must be clean: no commit (not just the final diff) may contain secrets, real data or personal details, and fix-up or "oops" commits are folded in, so the branch reads as one or a few meaningful, signed-off commits. If something undesirable was pushed, rewrite the branch (for example `git reset --soft origin/main` and recommit) and force-push that branch only, never `main` or another shared branch. Check with `git log -p origin/main..HEAD` before merging.
- **Nothing writes to external accounts without approval.** App Store Connect submissions, emails, redeploys, repairs, and public posts wait for explicit approval in the app ([SECURITY.md](../../SECURITY.md)).
- **Say what the code really does.** When behaviour changes, update [PRIVACY.md](../../PRIVACY.md), [SECURITY.md](../../SECURITY.md), [README.md](../../README.md), [CHANGELOG.md](../../CHANGELOG.md), and `docs/` together.
- **Safari tabs:** automation reading Safari pages goes through `SafariAuto` (`Sources/HmunmawiApp/SafariAuto.swift`): open its own tab, tag it, locate by tag (never `front document`); only when a page wiped its tag fall back to the recorded window and place on the same site, under the lock, and tag it again; a tab that cannot be told from the owner's is shown, never closed by guessing; look up and act in one AppleScript call; close on every path, and hold `safari.lock` throughout (`SafariAutoTests`).
- **Add-ons never receive keys.** See [docs/ADD-ONS.md](../../docs/ADD-ONS.md) before modifying the add-on host.
- **Signing:** sign every build with the same certificate (`SIGN_ID` or `scripts/.sign-id`); check with `Hmunmawi --verify-secrets`. Official releases require a matching designated requirement (`scripts/check-designated-requirement.sh`, [docs/RELEASING.md](../../docs/RELEASING.md)).
- **App Store Connect API:** never use deprecated v1 IAP/subscription image, localization, or submission endpoints; use `/v2/...` resources under `InAppPurchaseVersion`, `SubscriptionVersion`, and `SubscriptionGroupVersion`.
- **Native dependencies only:** use Apple native frameworks and libraries (plus existing pinned Sparkle `2.10.1` for signed updates). Never add `npm`/Node packages or unapproved third-party dependencies.
- **Performance & energy invariants:** keep the main tabs (Studio's too, when on) mounted via lazy keep-alive `ZStack` and pass `isActiveTab` so inactive tabs pause 60s background tasks (`AutomationExtras`, `LeftoverTabsCard`, `SearchHealthCard`). Never add idle Metal shaders, infinite Core Animation `breathes` on healthy dots, or `Timer.publish` polling loops; use `MinuteClock` (which suspends when windows are occluded), event-driven `KeepAwake` (`IOPSNotificationCreateRunLoopSource`), conditional `Routines` `beginActivity` (released when no Mac routines are enabled), single-pass `TwoColumnLayout`, and `AppModel.CheckProgress` / `BatchProgress` / `requestedApp` for synchronized progress and deep-linking.
- Report security issues privately per [SECURITY.md](../../SECURITY.md), never in public issues.

### Mac permissions

- Permissions must survive updates: keep a consistent bundle id, Team ID, and helper binaries launched by the main app.
- Check permission state silently without prompting (`AXIsProcessTrusted`, `AEDeterminePermissionToAutomateTarget` with `askUserIfNeeded=false`, `UNUserNotificationCenter.notificationSettings`, `EKEventStore.authorizationStatus`).
- Never edit `TCC.db` or disable SIP; direct users to `Settings → Permissions`.

## Standing rules (29 Nov 2026)

- GitHub sign-in gate: at any GitHub "Confirm access" (sudo mode) or sign-in page in the logged-in Safari session, always click **Use GitHub Mobile** (a push to the owner's phone; not the passkey, which only shows a QR code on this Mac). Read the digits from GitHub's own text ("Enter the digits shown below…"), tell the owner in the chat and by message, never guess a number from other text on the page (29 Nov 2026 a wrong number was sent and had to be corrected), do not block the chat waiting, close the tab afterwards.
- Git hygiene: before removing a worktree or folder run `git status` in it (uncommitted AND untracked files); never force-remove one that has changes. In any checkout that other jobs write to, never overwrite a file by path with `git checkout origin/main -- <file>` unless `git diff` shows the local file equals the pre-merge origin version; do the work in a worktree off origin/main and copy only your own changed files in. Every checkout's `git config user.email` must be the owner's GitHub no-reply identity, never a placeholder such as `test@example.com`.
- Repo-maintainer websites (the maintainer's own workspace only): the maintainer's own sites run on Cloudflare Workers (`AddOns/vercel` stays supported for Hmunmawi end users). Never mix owner-specific website config into public app defaults.
- Hmunmawi releases: the next version is one above the latest GitHub release; every pending fix ships in ONE release, never one release per fix. Only the coordinating session runs `scripts/release.sh`, installs that exact signed build on this Mac, tests it thoroughly, and runs `scripts/publish-release.sh`; helpers and sub-agents never release, publish or install. Publish only after a signed-off `build/mac-test-<version>.record` matches the zip.
- Destructive UI automation (Disconnect, delete, remove): before confirming, read the dialog text and check it names the intended target; a second press by button index can land on another connection (29 Nov 2026: App Store Connect's Disconnect was pressed by mistake). Disconnect on a Hmunmawi connection marks it disconnected (`HMDisconnectedConnections`): the automatic key recovery and the Vercel auto-setup skip it until a key is saved again; never restore a disconnected connection's key by hand.
- Single source of truth: Hmunmawi drives everything. Leave no old copies that could conflict or duplicate: when a change replaces something, remove the replaced backup files, unused tokens, merged local branches and worktrees, and dead scripts and docs lines in the same change. Keep a branch only when its work is not in `main`.
- Automatic setup never guesses by broad words: a key found in a file is only filled in on its own when its name belongs to that service (`KeyFinder.autoSafe`); the broad words (TOKEN, API_KEY) only fill the list a person chooses from.

## 29 Nov 2026 (owner): remove stale branches

- 29 Nov 2026 (owner): Stale branches are removed, locally AND on the remote, once their work is merged and the tests, checks and verification have passed: the feature/fix branch, its worktree and its remote branch go in the same session, so nothing stale, unused or outside the process is left behind. Applies to every agent, Claude session, Grok Bot and Mac job, in every repo. Guardrails: `git status` and `git log origin/main..<branch>` first (never remove a branch with unmerged or uncommitted work; say which one is kept and why); never `main`/`master`, release or shared branches, or tags; never rewrite published history. This replaces the older "never delete remote branches" line for merged and verified branches only; the weekly sweep lists leftovers (merged remote branches, `git worktree list`, local branches whose upstream is gone).

## 29 Nov 2026 (owner): earnings and currency are the most critical feature

Never show a wrong, partial, stale or mislabelled earnings number (1.7.8 fixed a Money card that labelled a 7-day or whole-history snapshot "14-day").
- One function for the card: `MoneyWindow.earnings` (Sources/HmunmawiCore/MoneyWindow.swift): the 14 calendar days ending at the newest report day, from Apple's daily rows (60-day window, not the 9-day event list); a sender snapshot only when the rows can't cover the window, shown with the days its own label states ("sales window" when it states none). Every figure carries its window and an "as of" date.
- Currency without a rate is never dropped or cached as complete: `SalesMath` keeps the day uncached, marks it `partial` with `not_converted`, retries after an hour; `RateBook` (HmunmawiProtocol) merges rates: primary (ECB) wins, then the dollar pegs (`CurrencyPegs`, one list for the app and the add-on), then the secondary quote only for what neither has, labelled "estimate". `Money.total` returns the sum and the count of payments not converted ("+ N payments not converted").
- Two senders for one day: `DailyEvents.oneSourcePerDay` keeps Apple's (`appstoreconnect`) row, then the newest; keys use the normalised short app name. Re-read days use the `sales2-` key, partial ones `-partial`.
- Rates refresh daily while the app is open and say "rates of <date>" after 3 days; a display currency without a rate is refused.
- The sales schema marker `hm-sales-schema` (State) triggers a one-time clear of cached days and backfill marks when it is below 2; bump it only for a real repair, never casually.
- Every change here needs tests (Tests/HmunmawiCoreTests/MoneyTruthTests.swift, Tests/HmunmawiAppTests/MoneyTruthAppTests.swift, MoneyWindowTests.swift) with synthetic numbers: never put the owner's real earnings in a test or a comment (this repo is public).
