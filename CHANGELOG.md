# Changelog

All notable changes to Hmunmawi are listed here, newest first. Version numbers follow [Semantic Versioning](https://semver.org).

## 1.9.27 (build 243), 2 Jan 2027

**In plain English**

- **Studio (Beta), off until you switch it on.** A fifth page that makes short vertical videos about your apps with an AI presenter you choose. You make the picture and clips on a video website you already use, or let Hmunmawi make them with your own Google Gemini or fal key; it shows the highest price before every step and stops at your monthly limit. Hmunmawi checks the words, adds captions, your app screen, an end card and even sound, and saves the video. It goes to your YouTube channel only after you click "Yes, schedule it" for exactly that video.
- **Crash and problem counts now cover only what your users had**, so test runs and background scripts no longer show up as problems.

**Added**

- Studio page (⌘5) and Settings → Studio. Each Short has its own folder; restarts carry on from the last finished step, and a cut-off upload asks first and never uploads twice.
- `hm studio-*` commands to prepare and finish a Short. Paying, uploading, starting Google Flow, changing a scheduled Short and settings stay yours. `studio-publish` and `studio-generate` always wait; their cards open the Studio page and can't be approved anywhere else. One new agent rule, "Make paid videos"; uploading always waits for you.
- A signed, sandboxed helper opens every file from a website and finishes the video: no network, no keys, files only in that Short's folder.
- Guided YouTube sign-in: three steps with your own free Google project, then your browser. A sign-in saved for the YouTube connection goes on working. Public Shorts show views, average percent watched and, when YouTube gives it, where viewers stopped.
- **Studio works in Google Flow itself** (Settings → Studio → Google Flow: Automatic, or By hand). It opens Flow in its own Safari tab, checks the account and your credits, adds the picture and the text, presses create once, and downloads the clips in 1080p or 720p. It waits while you use the Mac, never buys anything and never starts the same thing twice. While it needs the mouse, Safari's window fills the screen and then goes back to its size; a banner over a button is waited for. `hm studio-flow-check` tries it without using credits.
- When Google Flow gets in the way, Studio tries once more by itself, then shows a note on your screen (Continue, Open Flow, Stop) and waits up to 30 minutes.
- Your own video prompt on a video website, and several website accounts with their credits and reset dates.
- With your own key: one picture, then four clips, each started by your click with its highest price on the button. A monthly limit ($10 until you change it), counted before every call. A call that may have gone through is never repeated by itself, and what you paid for is fetched after a restart, a Stop or with Studio off.
- **Make Shorts by itself** (off): at most one Short a day, when a posting time in the next 7 days has none, inside your limit, up to Watch. Uploading always waits for your yes.
- Screen recordings of your app inside a Short, and the App demo kind.
- Your own video as a Short: captions from what you say, even sound, end card and schedule; the AI mark is asked for each one.
- Change the time or text of a scheduled Short, or take it off the schedule, after you allow one extra Google right. Each change is read back from YouTube.
- The other Shorts on your channel, posting days without a Short (with one notification the day before), a related-video reminder, and an App Store link per app for your channel.
- "What works": from 20 public Shorts on, what clearly stands out by percent watched.
- Scenes by app mood, kinds of Short, three first lines to choose from and hints before anything is made.
- An app update waits for a running upload or paid call, and Quit asks first.

**Changed**

- Crash figures and open Sentry problems now cover only what your users had. A version that wasn't on the App Store yet that day (a test run on your own device reports as "production" too) is left out once App Store Connect shows it was unreleased; anything unclear still counts. Open problems come only from production builds (TestFlight with its switch) of projects that have app sessions, so scripts and background jobs never show. Websites that are down always show. Sentry connection 0.3.0.
- Connections: an add-on you added yourself asks for your OK again after any change to its files, and the screen also says which sites each of its keys may go to. Connections that come with Hmunmawi carry on after an update as before, and add-ons that didn't change stay allowed. An add-on that changed since you last allowed it may ask once after this update.
- Apps: an app's tab turns amber only for a serious problem, and says why when you hover. A smaller note, such as one country's rating, no longer makes a live version look like it needs attention.
- An approval key read late no longer makes your own add-ons ask again, and a Studio request left waiting says Studio is off.
- A renewal's details say "Paid period from" instead of "Bought": Apple reports a renewal some hours before the new period starts, so the old word could show a purchase later than its own notice.

## 1.9.26 (build 242), 27 Dec 2026

**In plain English**

- **A paused job no longer needs fixing.** When you pause a job, its old failure goes away on Today, in the menu bar and in the health check. If you switch it back on and it fails again, you see that as usual.

**Fixed**

- Health: a routine paused in Hmunmawi kept its last failure (and any amber "needs a look" row) for a day, unlike a deleted routine or a launchd job that is off. The shared still-open rule now covers paused routines, and the closing note is stored, so every screen, the portal page and `hm` agree.

## 1.9.25 (build 241), 27 Dec 2026

**In plain English**

- **X numbers through X's official API.** A new, optional connection reads your followers and the views, likes and replies of your posts from the last 7 days with your own X key. X charges you for it: about $2 a month for 10 posts a week, about $15 at most at X's prices of 27 December 2026.
- **A clear warning about X in Safari.** X's rules forbid apps from reading or controlling its website, and X may suspend an account for it. Hmunmawi now says so next to the four features that do this: X numbers, reply ideas, the unfollow list and automatic unfollows. They still work and stay off until you switch them on.

**Added**

- Connection *X (official API)* (`x-api`): one paid read per UTC day, at most 100 posts, saved so restarts and wakes don't pay again. A missing view count leaves the total empty instead of too low, and numbers older than 36 hours show their date. Tested with sample answers from X's documentation, not with a paid X account.
- X numbers come from one source at a time: while the official connection has read, the X file and the timed Safari read of your numbers rest.
- `hm set key=x.safari_read value=true` answers with the same warning, so an agent can pass it on.

## 1.9.24 (build 240), 27 Dec 2026

**In plain English**

- **Phone alerts wait instead of getting lost.** ntfy.sh allows 250 free messages a day per internet address. When they are used up, Hmunmawi keeps your alerts and sends them right after the limit resets.
- **You see it when alerts can't go out.** The ntfy connection turns amber and says how many alerts wait and until when, instead of showing "Connected".

**Fixed**

- ntfy: a used-up daily limit was tried six times in about half an hour, then the alert was dropped. The add-on now reads ntfy's own count (`/v1/account`, nothing is sent) when it is refused, and the app holds the alert until the reset time ntfy names, at most 25 hours ahead and never for an alert older than 36 hours. One that would come out in quiet hours waits until they end.
- ntfy: when several alerts went out as one message and ntfy was busy, only the first was tried again and the others were dropped at once. All of them are kept now.
- Connections: a passing check no longer hides an alert that didn't arrive; only a delivered one clears it. `hm status` has a new `waiting` text for each connection, and `hm send-test` says so when the test alert has to wait.

## 1.9.23 (build 239), 26 Dec 2026

**In plain English**

- **Predict knows what is missing.** Apple's reports arrive a day or two late. Predict now tells the AI which days are missing from the month so far, with the live estimate for them.
- **Your newest key is the one that counts.** If the app ever has to read a key again, it takes the one you typed last, not an older file. A removed AI key stays removed.

**Fixed**

- Money, Predict: the AI took a month on its last day for finished while the newest days were not in the total. The prompt names Apple's newest report day, the days after it, the live payments since (count and estimate) and days not read yet; without a live estimate it gives no amount. It also names the month's first and last day (Apple's months are not calendar months), and a longer answer is no longer cut off after 400 characters.
- Key recovery: a key typed in Settings over an older one takes the older file's place as the source (`SecretSourceDefaults.rememberTypedKey`); keys typed before this version are adopted at launch. The key in use is never changed.
- AI settings, Remove key: the key came back at once from the file it was found in. A removed key now stays removed until you save one again.
- Guide picture "Why people stop paying": the remaining payment figures are covered.

## 1.9.22 (build 238), 26 Dec 2026

**In plain English**

- **Your portal page says what it covers.** Earnings, store figures, crash-free and recurring revenue name their days, and every section names its app or site. Lifetime earnings match the Money cards.
- **No made-up numbers.** Percentages of 1% or less are right, views X didn't give are left out instead of shown as 0, and the next certificate date is the soonest one.
- **A stricter public copy.** "Safe to show anyone" now also leaves out the list of things that need a look.

**Fixed**

- Portal page, Earnings: the figure is the lifetime net from `money.lifetime_inr` with its range; without it, the sum of the months with their first and last month (it said "since launch"). A month without an exchange rate makes it "≥".
- Portal page: sections after the twelfth were dropped, so one app's "Renewals" could stand there without its name. All sections are shown, and a section names its app or site when there are several.
- Portal page: percentages from the script feed are read as 0-100, as on the app's own pages (0.8 was shown as 80%).
- Portal page, Developer account: the next certificate date follows the same rule as the Health check, and each certificate says its kind.
- X at a glance (portal page and Growth): a post with 0 views has no view count from X, so none is shown.
- Portal page: one full stop after a section's sentence (also on a website's front page), the report day under the plans when the paying count is live, chart dates under the ends of the line, and up to four figures per section instead of three.
- Portal page, Attention: the same list and order as in the app, the most serious first (it knew other severity words than the script feed sends), each with the days or countries it covers.
- Portal page: crash-free says "last 7 full days" and YouTube views "all time"; Google Search names its site, as Bing does.
- `store.signals` may send `from` and `to`, the days its conversion covers.
- Cloudflare: "daily unique addresses added up over 7 days", because the same visitor counts once each day.

## 1.9.21 (build 236), 26 Dec 2026

**In plain English**

- **Subscribers, up to date.** When live payments reach Hmunmawi with full details, your paying count includes today's starts, stops and refunds, with Apple's last count and its day beside it. Without them you see Apple's count with its day.
- **Refunds count as refunds.** Days with a refund showed too much money. They are read from Apple once more and put right on their own; this can take a day or two.
- **A closer live estimate.** Earnings since Apple's last report follow the price each customer paid and the day Apple files the payment under.

**Fixed**

- `PayingNow`: one rule for the paying count (Apple's newest report plus later notifications: starts, first payments after a trial, failed and recovered payments, expiries, refunds and reversed refunds), used by Today, the menu bar, the app pages and the portal. Notifications without type and environment make no live claim. The weekly digest, share cards and the portal's report figure name the day of Apple's count. `MRRNowcast` replaces `SubscriberNowcast` and values the same changes.
- Auto-renew on, off and unknown come from one source and are shown in the Money card's MRR note.
- `SalesMath.summarize` takes refunds, partial refunds and upgrade credits off whatever sign Apple puts on the units. Older days are read once more (12 per hourly check, newest first, with their own mark); only days with money given back are stored again, under a `-refund` key. An old day never sends an alert.
- `LiveEarnings`: renewals count on their purchase date, a payment Apple files a day early or late is neither counted twice nor lost, another price of the same product is scaled, and a refund whose size isn't known waits for Apple's report. `money.portal` carries `unit_prices` and `unit_counts` for this.
- A payment for an app with several words in its name no longer lands under its first word.
- Apple's subscription events are asked for again on every hourly check until the day is published, not every 6 hours.
- "Turned renewal off" now reads "ended" where the figure is Apple's Cancel event.
- X engagements for the week use X's own total when the X file has it.
- The script feed may send `paid_customers` and `paid_conversion` in `history.series`; they are named, compared day by day and shown in percent.

## 1.9.20 (build 235), 25 Dec 2026

**In plain English**

- **Approved mail goes out once.** If a send ends without a clear answer, the card says it may already have been sent and asks you to look in your Sent folder. Only you can send it again.
- **Today shows the newest numbers.** Cards no longer keep an earlier number after new ones arrive or the day changes, and a source that measured nothing no longer shows as 0.
- **Your lists are safer.** Subscribers, outreach marks, wording rules and deal listings are in the daily backup, a damaged file is never overwritten, and bringing back an older copy never undoes an unsubscribe.

**Added**

- `scripts/uitest/run.py`: a click and speed test on a sealed copy. It skips setup, visits every page, project and Settings pane, closes everything it opens, and fails on a crash, an empty page, a wrong total or a passed speed limit.
- Offer codes that end soon are part of the expiry reminders.
- `OwnFile`: missing, readable and unreadable files are told apart.

**Fixed**

- Outreach, deal and release mail is marked before sending (`Job.sendStarted`); `SMTPError.maySent` covers a lost answer after the message was handed over; the Safari sender no longer reports success while the compose window is still open.
- `AppModel.snapshotRevision` is observed and follows the day and the project; the flow, automations and menu bar caches follow it.
- Health counts broken connections; Reach names the sites it left out; release timelines use Apple's public day and calendar windows; expiry countdowns use calendar days; whole-account money is labelled as such.
- Reach, Money and Health lay out faster; fix scripts stop after 30 minutes; Safari helpers after 15 seconds; checking a long activity log no longer loads all of it at once.
- The search health check closes only the Safari tab it opened.
- An outreach email an agent asked for keeps its marked card when its send is unclear, also after bringing back a backup.
- Bringing back a backup keeps subscribers and outreach marks added since, and a list that was already damaged in the backup never replaces a good one.
- `playbook.act` is owner only for agents, and a failed approval is reported as failed.
- Backups that failed are listed under "Went wrong", not as healed. Customers' email addresses in offer code campaigns stay covered until you press **Show emails**.
- VoiceOver can open the Today cards; empty Today pages are centred; Apple news titles no longer show Markdown marks.
- A freeze of a second or more says in the log what the app was on and whether it was busy or waiting for the Mac, and a short freeze no longer hides a long one in the same minute.
- Answers from connected services are no longer kept in a web cache, and a year of sales is read again only when something changed, not every 20 seconds.
- YouTube watch time is left out when YouTube didn't send it (it showed "0 minutes watched"). The crash-free number names its day, and the check inside says "last 7 days".
- When your workspace keeps page titles as they are, next steps no longer advise rewriting them.
- One-time offer codes from batches with different end dates show each date, on the Offer codes card and in the Expiry watchdog (both showed the earliest).
- Zoho Mail through Claude Code no longer says "Claude is paused" on every Mac without a workspace folder: the app now finds its own pause check.

## 1.9.19 (build 234), 24 Dec 2026

**In plain English**

- **Clean project switching.** Switching projects now immediately clears the previous project's cards and advice history so unrelated data never flashes or sticks on another project's Today page, and Today's story shows only the selected project's Needs OK count.

**Fixed**

- Included `ProjectStore.shared.selectedID` in `AppModel.cachedVisibleSnapshots()` and filtered snapshot rows synchronously by `ProjectStore.shared.shows(_:)`.
- Added `AppModel.handleProjectSwitch()` called synchronously from `ProjectStore.shared.onChange` to clear stale memo/signature/events/waiting before async refresh finishes.
- Switched `StoryCard`'s `Needs OK` chip to `model.visibleWaiting`.
- Added `NextSteps.scopedResults(_:showsText:)` filtered through `ProjectStore.shared.shows(text:)`.
- Added `ProjectSwitchIsolationTests` verifying immediate project isolation for snapshots and `NextSteps` results.

## 1.9.18 (build 233), 24 Dec 2026

**In plain English**

- **Project-scoped approvals.** When you pick a specific project (such as a standalone website), the Needs OK tab count, waiting-approval lists, and Approve all action now show and approve only items belonging to that project instead of mixing in unrelated apps or shared items.

**Fixed**

- Added a cached `AppModel.visibleWaiting` subset scoped by `ProjectStore` (keeping `AppModel.waiting` global for dedup, safety checks, menu bar, and agent callers).
- Populated `WaitingAction.app` from `event?.app ?? job.payload[path: "app"]?.string` with no extra database queries.
- Updated `Today`, `Log (N)`, `Log > Needs OK`, `AutomationsPage`, `Dashboard`, and `approveAllNonCritical()` to read `visibleWaiting`.
- Added `WaitingScopeTests` verifying website project scoping (`includeShared == false`) and All Projects mode.

## 1.9.17 (build 232), 23 Dec 2026

**In plain English**

- **Clearer Custom Product Page notes.** When live Custom Product Pages show 0 reported visits while your Default App Store page already has traffic, Hmunmawi now confirms analytics tracking is active and explains Apple's ~5 opt-in visitors per day privacy threshold instead of telling you to wait 1-3 days after approval.

**Fixed**

- Added `CppCardFormatting.emptyBannerText(window:latestDate:defaultViews:)` and used it in `PageTestsPart.statusBanner` so empty-row guidance matches the selected window (`7d` / `30d`) and whether the Default App Store page already has recorded views.

## 1.9.16 (build 231), 23 Dec 2026

**In plain English**

- **Easier subscriber adding and CSV import.** Paste one or more names and emails in any common style (with or without `< >`, straight or smart quotes, commas, semicolons, spaces, or new lines), and import CSV exports with `First Name`/`Last Name` columns, UTF-8 BOMs, or no header row. Example placeholders now show `< >` accurately, and only invalid entries remain in the box for quick fixing.
- **Send to one person, a subset, or everyone - with per-user notes.** Draft a release update for a single subscriber (including an explicit follow-up if they already received that version), a checked subset, or the full list. Inside **Log → Needs your OK**, toggle recipients and customize any person's subject/body on top of the shared release note before approving.

**Fixed**

- `ReleaseSubscribersSheet` renders both email placeholders with `Text(verbatim:)` / `prompt: Text(verbatim:)`, keeps only invalid tokens when an import has errors, adds row selection checkboxes and per-row **Draft note** (with explicit resend confirmation when already sent), and offers **Open in Log** after queuing a draft.
- `ReleaseSubscriberImport.parse` accepts `"Name" email`, `Name email`, smart quote pairs, trailing `:` / `-` / `·` / `|` name punctuation, optional `mailto:` prefixes, multi-bracket and space-separated entries (only when every segment is valid), UTF-8 BOM CSVs, snake_case and `First Name` + `Last Name` headers, and headerless 2-column `Name,email` / `email,Name` rows (requiring at least one letter in the name).
- `ReleaseSubscribersStore` and `ReleaseSubscribersApp` support optional `target_emails`, `recipient_overrides` (capped at 300/10,000 chars), and single-user `allow_resend` on `release.notify` jobs, reload the latest job payload from `Store` on send, run all-or-nothing pre-flight lint on every effective message, report accurate target-scoped `skipped` counts, and block overlapping waiting drafts while allowing non-overlapping personal drafts.
- `ReleaseNotifyWaitingRow` adds a collapsible **Recipients** editor with `All` / `None`, checkboxes, **Send only**, inline **Customize** (pre-filled with personalized shared text, live lint, and per-recipient **Send test**), overlap warnings, and live `Send to 1` / `Send to N` / `Send batch (N)` labels.

## 1.9.15 (build 230), 23 Dec 2026

**In plain English**

- **Real-time App Store release status.** Direct App Store Connect snapshots now always win over stale script-feed copies, and **Your week, in a story** refreshes immediately as an app moves through Waiting for Review, In Review, Approved, and Live.
- **Website health reads script checks.** When an external monitoring script sends `site.up` events, Hmunmawi now counts fresh answers from the last 24 hours instead of staying on "Not checked", while keeping open `site.down` alerts on top.
- **Clearer weekly story lines and credit dates.** Multi-day rolling totals read as totals instead of averages, headline highlights stop before "for", and rolled monthly credit arrival dates are clearly shown as expected estimates.

**Fixed**

- `ComingSoon.releases(from:)` now always prefers `appstoreconnect` `release.snapshot` rows over other sources for the same app, and `WeeklyStoryCard` now keys its `.task(id:)` on each release's app, version, status, and parked state instead of only counts.
- `WebsiteCheck.now(down:ups:)` in `HealthCheck` and `HealthPage` now folds fresh `site.up` events (within 24 hours) into website status, reports page counts when `payload.pages` is provided, preserves the built-in watch's single-page note, and avoids assuming single-page coverage when a script omits `pages`.
- `InsightEngine.rollingTitle` formats non-per-day rolling totals (e.g. `, 7 days`) as totals instead of averages, `Kit.glowRange` stops highlighting at `"for"`, and `Credits.current` marks rolled monthly `next` dates with `nextIsGuess = true` so `Credits.nextLine` displays them as expected estimates.
- Refreshed an app icon entry in `docs/wall-of-apps.json`.

## 1.9.14 (build 229), 22 Dec 2026

**In plain English**

- **Numbers you can check.** Running totals are read per day, churn is a real percentage, the crash-free rate is for the live version, and X views that couldn't be read are named as missing instead of counted as 0. The main cards have an ⓘ that says what is counted, for which days, from which source and when it was read.
- **Your iCloud backups open again, and tell you how they're doing.** Settings → Backups shows the last copy, warns when it is more than 3 days old, and has one button to unlock the old backup key. You can also start with a new key; older copies are kept.
- **The approval key lives only in the Keychain.** It is replaced once by itself, and what you approved stays approved. If this copy can't read the key, one screen lists everything to approve again.
- **Customer list you can trust.** Remove asks first and can be undone, and a removed person can't come back through an import. Taking someone off one app leaves their other apps alone.
- **Your own email sign-off.** Set it under Outreach → Setup. Update notes and outreach emails wait until it is filled in.
- **It asks before it removes** a project, a rule, an agent badge, an AI account key or a saved outreach entry.

**Added**

- `CardFacts` / `CardInfo`: ⓘ texts whose period, source and date come from the records behind the number; `CardInfoTests` fails when a main card has none.
- Do-not-mail records in `release-subscribers.json` (`removedAt`, `exceptApps`), with **Forget** to lift one.
- `TrustKeeper`, `BackupKeyVault` and the **Approve again** sheet; **Unlock old key** and **Start with a new key** in Settings → Backups.
- `x_drafts` switch, and a permission of its own for agents to read customer email addresses (`subscribers-list`), off until you allow it.

**Fixed**

- The approval key is no longer kept in the app's preferences or in new backups.
- Subscriber sheet: full-width search, title no longer wraps, the draft button names its app, unsaved template text is asked about before it is replaced.
- `outreach-check` asks before it runs, and agents can't name Python folders.
- PRIVACY.md lists every address the app contacts, checked by a test.

## 1.9.13 (build 228), 21 Dec 2026

**In plain English**

- **Draft update note spam check uses the live App Store version.** When drafting release notes for a newly live version before the next background poll, Hmunmawi now passes the freshly fetched App Store version to the lint check instead of comparing against the stale cached snapshot.

**Fixed**

- `ReleaseSubscribers.draftNotification(...)` updates `versions[app]` and `versions[ComingSoon.shortName(app)]` to `ver` before calling `ReleaseNotifySpamLint.problem(...)`.

## 1.9.12 (build 227), 21 Dec 2026

**In plain English**

- **Live App Store check when drafting release notes.** Clicking **Draft update note** now checks the App Store directly via iTunes Lookup so newly approved releases are picked up immediately without waiting for the next background poll.
- **Today header keeps celebrating recent sales.** After a purchase or renewal, the Today headline stays warm for 2 hours instead of flipping straight to "The cash register is napping" when a routine background event arrives.

**Fixed**

- `ReleaseSubscribers.draftNotification(...)` calls `fetchAppStoreLiveVersion(appID:)` (4s timeout, ignoring local cache) and falls back to cached snapshots only when offline or unavailable.
- `LastSeen.recentSaleHeadline(_:now:)` keeps showing today's gross total and latest sale age for 2 hours when `sales` since `last looked` is empty.

## 1.9.11 (build 226), 21 Dec 2026

**In plain English**

- **Reliable X impressions.** X removed view counts from the profile timeline DOM in December 2026. The Safari X reader now reads official 7-day totals from Account Analytics (`x.com/i/account_analytics`) and falls back safely without ever overwriting real view counts or showing impossible >100% engagement rates.

**Fixed**

- `XNative.analyticsJS` and `parseAnalyticsText(_:)` read X's semantic Account Overview summary (starting after `Impressions` so chart legends above it never shadow `Likes` or `Replies`).
- `XNative.scanFunction` adds URL-anchored `/analytics` and per-button `aria-label` fallbacks alongside `[role=group][aria-label]`.
- `XNative.merge(fresh:previous:now:)` preserves positive `impressions` and non-empty `text` across reads.
- `XNative.viewsReliable(_:)` suppresses broken `0`-view fallbacks in `totals_7d` (`views_status: "unavailable"`) and `glance()`.
- `XSafariReader.readIfDue(force:)` also fetches `x.com/i/account_analytics` when available (non-fatal on Free X accounts).

## 1.9.10 (build 225), 21 Dec 2026

**In plain English**

- **Google Accounts routing in Settings.** Configure your Google Search Console email, Google Cloud Console email, and default Cloud project ID under Settings -> Connections. API actions run first, and web-only Safari fallbacks automatically route with `authuser=` so multi-account switching never lands on the wrong Google profile.

**Added**

- `GoogleAccountConfig` and `GoogleAccountsStore` saving locally to `~/Library/Application Support/Hmunmawi/google-accounts.json` with `0o600` permissions (no emails stored in git).
- `SafariFix.needsAccountSwitch(_:)` and optional `googleAccounts` routing in `SafariFix.openScript(...)` to inject `authuser=` and default `project=` parameters.
- **Settings -> Connections -> Google Accounts (Search Console & Cloud Console)** UI with email validation, **Prefer API before Safari fallback** toggle, and routed URL preview (`#124`).

## 1.9.9 (build 224), 20 Dec 2026

**In plain English**

- **Search numbers catch up sooner.** Google Search Console now uses the latest day Google has published, so the app is not left three days behind when newer rows are already in.

**Fixed**

- Search Console windows now end on Google's latest available day (`SearchConsoleWindow`), the same way Bing ends on Bing's latest day.

## 1.9.8 (build 223), 18 Dec 2026

**In plain English**

- **Reach now says what it counts.** The big Reach number is how often your pages showed up in Google and Bing results plus YouTube views, which is not the number of people. The card now says exactly that, so 18,867 is no longer read as 18,867 visitors.
- **Money names the day of its subscriber count.** "15 people pay for your apps right now" became "15 people were paying for your apps as of 16 Dec", because Apple's subscription report is a day or two old.

**Fixed**

- Money card sentence: `StoryWords.payingSubscribers` builds it from the subscription report's newest day (`MoneyWindow.asOfText`), with the plural/singular forms and a no-date fallback that claims neither a date nor "now".
- Reach card: sentence, footer and tooltip say impressions (Google, Bing) and views (YouTube) over the last 28 days; the tooltip no longer calls YouTube views "impressions" and points to Growth for real visitors. Wording only: no number, window or data source changed (`StoryWordsTests`).

## 1.9.7 (build 222), 16 Dec 2026

**In plain English**

- **Live OpenAI & AI account reload on Today.** Clicking the reload button on the AI & subscriptions card now immediately fetches fresh spend data from connected AI accounts (including OpenAI) and clarifies when a monthly spend limit is set by you.

**Fixed**

- Passed `force: true` from the AI & subscriptions reload button through `UsageWatch.refresh(force:)` and `AIAccounts.refreshAll(force:)` before rebuilding readings (`#117`).
- Clarified `(limit set by you)` on spend-only API rows (OpenAI, xAI) and updated `Limit $` help text in `Settings -> Connections` (`#117`).

## 1.9.6 (build 221), 16 Dec 2026

**In plain English**

- **Self-healing Open at login across macOS updates.** Hmunmawi now automatically refreshes its background login agent (`SMAppService`) if macOS leaves a stale launch constraint after an OS upgrade or app update, preventing *"Hmunmawi quit unexpectedly (Launch Constraint Violation)"* popups on reboot.

**Fixed**

- Added `LoginAgentRepair` (`Sources/HmunmawiApp/StaleLaunchAgents.swift`, wired in `AppModel.load()` and `PermissionsView.askOpenAtLogin()`) to detect `needs LWCR update`, `spawn failed`, `EX_CONFIG`, or build-version drift via `launchctl print` and re-register safely once per session (`#115`).
- Skipped window re-activation in `HmunmawiApp.ensureSingleInstance()` during background `io.github.priyevsingh.Hmunmawi.agent` `RunAtLoad` handoffs, with offline unit tests in `Tests/HmunmawiAppTests/StaleLaunchAgentsTests.swift` (`#115`).

## 1.9.5 (build 220), 16 Dec 2026

**In plain English**

- **Custom Product Page (`CPP`) performance inside Apps.** See Views, New Downloads & Redownloads (automatic app updates excluded), Install Rate (`CVR`) vs your Default store page, top traffic source, and a 1-click `?ppid=` share link directly under each app card, with a one-click **Turn on stats** button when App Store analytics are off or paused.

**Added**

- `CppAnalyticsMath` TSV parser, Default-page alias normalization, update-download filtering, and `CppAnalytics` incremental S3 fetcher (`AddOns/appstoreconnect/CppAnalytics.swift`, `Sources/HmunmawiPluginKit/CppAnalyticsMath.swift`, `#112`).
- Strict `NetworkGate` S3 host allowlisting without credential leakage (`AddOns/appstoreconnect/manifest.json`), `Store.replaceableKinds` + `EventWindow.epoch` reactivity (`Sources/HmunmawiCore/`), and upgraded `PageTestsPart` UI cards (`Sources/HmunmawiApp/Nominations.swift`, `SettingsView.swift`, `#112`).
- Offline tests in `Tests/HmunmawiCoreTests/CppAnalyticsTests.swift`, `AddOnHostsTests.swift`, and `Tests/HmunmawiAppTests/CppCardFormattingTests.swift` (`#112`).

## 1.9.4 (build 219), 15 Dec 2026

**In plain English**

- **Cloudflare Edge Security checks.** Hmunmawi now checks any connected Cloudflare zone for custom WAF exploit-blocking and burst rate-limit rules, flagging unprotected sites with simple Cloudflare Dashboard or `cf` CLI guidance before bot floods exhaust your `100,000`/day Workers limit.
- **Refreshed Wall of Apps.** Rebuilt the Wall of Apps mosaic and app list with updated live icons.

**Added**

- Pure `CloudflareSecurity` ruleset parser and `sectionPayload` builder in `Sources/HmunmawiPluginKit/CloudflareSecurity.swift` with unit tests in `Tests/HmunmawiCoreTests/CloudflareSecurityTests.swift`.
- `Edge security (Cloudflare)` section snapshot and optional `Zone -> Zone WAF -> Read` guidance in `AddOns/cloudflare/main.swift` and `AddOns/cloudflare/manifest.json` (`#110`).
- Rebuilt Wall of Apps mosaic and listing assets (`#109`).

## 1.9.3 (build 218), 14 Dec 2026

**In plain English**

- **Pinned articles and real reply titles on your X card.** Hmunmawi's Safari X read now picks up pinned posts (including pinned quote posts and videos), published X Articles with their full titles, and the recipient or reply excerpt on Top replies instead of showing "a reply".

**Fixed**

- Updated `XNative.scanFunction` (`Sources/HmunmawiCore/XNative.swift`) to scope post extraction via `closest('article')`, extract X Article leaf titles, detect inline `Pinned` badges, infer `reply_to` from parent `<article>` nodes in `<li>` threads or leading `@handle` mentions, and extract text when `[lang]` is omitted.
- Updated `XSafariReader.readIfDue` (`Sources/HmunmawiApp/XSafariReader.swift`) to read `["with_replies", "", "articles"]` and merge `pinnedIDs`, `followers`, `replyTo`, and `article` across tabs cleanly.
- Preserved `reply_to`, `article`, and `top_replies[].title` across `XNative.file`, `XFileNumbers.glance`, `PortalPublisher.xRows`, and `GrowthPage.xGlance`.

## 1.9.2 (build 217), 14 Dec 2026

**In plain English**

- **AI accounts in Connections.** OpenAI, xAI, OpenRouter, and DeepSeek now live right inside **Settings -> Connections -> AI accounts** with the same non-destructive On/Off switch, inline status, Check Now, and Forget saved key flow.
- **Monthly spend limits and local ledgers.** Add an optional monthly USD spend limit to any AI account (or point a local usage JSON file at a JSONL spend ledger) to see a live progress bar in **AI & subscriptions** and trigger 80% or 100% spend alerts.

**Added**

- `AIAccountSection` and the **AI accounts** group in `ConnectionsForm` (`SettingsView.swift`) with non-destructive pause/resume (`AIAccounts.setPaused`) and `force` refresh (`AIAccounts.refresh(_:force:)`).
- Monthly USD spend limits (`HMAILimit-<provider>`) in `AIAccounts` and `CostsSheet`, live-day inclusion (`AISpendMath.monthUsedIncludingToday`), JSONL spend ledger support (`AISpendMath.sumLedgerMonthUSD`, `UsageWatch.reading(fromBotService:now:)`), and `tpl-usage-limit` (100% rule template in `RulesView.swift`).

## 1.9.1 (build 216), 14 Dec 2026

**In plain English**

- **Connections stay calm and non-destructive.** Turning a connection off now pauses checks while keeping its saved Keychain credentials intact, with a separate "Forget saved key..." action when you really want to delete them. Connection cards are collapsible with a top pulse bar, filters, and inline error diagnosis.
- **Google connections heal themselves.** When a Google Search Console or YouTube token expires, Hmunmawi refreshes it automatically using your saved refresh credentials instead of flagging a failure.
- **Fresh Wall of Apps icons.** Apps on the community Wall of Apps now pick up their current live App Store icons automatically.

**Added**

- Non-destructive Connections On/Off toggle (`AppModel.setConnectionPaused`), collapsible connection cards, top Pulse & Filter bar, inline error diagnosis, and explicit `Forget saved key...` action in `SettingsView.swift` (PR #105).
- Dynamic live App Store icon lookup for Wall of Apps (`WallOfApps`, `WallCommunity`, `scripts/wall-of-apps.py --refresh-icons`, `.github/workflows/wall-of-apps.yml`) (PR #103).

**Fixed**

- Self-healing Google OAuth token refresh via `SecretRebinder.rebind(..., force: true)`, `SecretStore.refreshFromSource`, and `NetworkGate.withGoogleUserToken` retry on `google_auth` (PR #104).
- Updated `@cloudflare/vitest-plugin` from `1.10.3` to `1.11.3` in `Tests/Worker` (PR #101).

## 1.9.0 (build 215), 14 Dec 2026

**In plain English**
- **Instant navigation and native macOS battery life.** Switching between Today, Apps, Log, and Automations is instant, idle GPU and background timer polling are gone so App Nap works normally, and Refresh / Approve All show live progress in both the main window and the menu bar.
- **Cleaner Bento dashboards across the app.** Apps, Log, and Automations use compact 3-segment layouts, Customer Release Subscribers and Outreach are quicker to act on, Today's Story drops dead space, and Your week, in a story summarizes the week with visual KPI tiles.
- **Clearer AI limits, faster reviews, and recallable Release Notes.** Expired local AI sources can be hidden and restored in one click, App Store Connect API quotas stay live, AI job pause shows exact reset countdowns, new App Store reviews poll every 10 minutes, and What's new stays dismissed after Got it with a dedicated Release Notes viewer in Settings and the Hmunmawi menu.

**Added**
- `UsageWatch` (`UsageReadingRow`): `sourceKey` tagging, 1-click hide (`eye.slash` hover button and context menu) backed by `HMUsageSourcesOff`, and a `Hidden:` restore footer; `AIPolicyPauseCard` reset countdown pill and active API credit vs blocked provider lane chips.
- `WeeklyStory.snapshot(_:)` and visual KPI Bento strip + semantic highlight rows in `WeeklyStoryCard` while keeping `plain(_:)` and `polishPrompt(facts:)` intact.
- `WhatsNewState.shared` (`@Observable`) for persistent `Got it` dismissal plus `WhatsNewHistorySheet` accessible from **Settings -> About -> Release Notes** and **Hmunmawi -> Release Notes…**.
- `AppModel.CheckProgress`, `AppModel.BatchProgress`, bounded concurrent `TaskGroup` refreshes, `FastReview` 600s polling in `asc-addon`, and `Credits.refreshLive(force:)` manual refresh bypass.

**Fixed**
- Eliminated idle 5s/60s timer and Metal shader energy drain (`KeepAwake` event-driven `IOPSNotificationCreateRunLoopSource`, `MinuteClock` window-occlusion pause, `Routines` conditional `beginActivity`, `StatusPill` static green state).
- `QuotaLedger.note` and `QuotaLedger.readings` now clear expired HTTP 429 `resetsAt` timestamps once live `200 OK` headers arrive so **App Store Connect API** stays on its aligned progress bar instead of folding into "Gone quiet".
- Aligned `UsageReadingRow` progress bars by moving the hide icon inline with the title, tightened `Detail` popover height sizing, and suppressed contradictory crash actions when `CrashFree` is healthy.
- Tests: `AgoTests`, `ServicesAppTests` (`UsageSourceHideTests`), `MailTests` (`expired429ResetClearsWhenLive200Arrives`), and `WhatsNewFileTests` (`dismissPersistsSeenAndStaysHidden`).

## 1.8.10 (build 214), 12 Dec 2026

**In plain English**
- **A red crash square now explains itself.** Click a day on the Stability card and you see what the number means, how many sessions that day had and the crash-free share, how many different people crashed (so you can tell one device repeating from many users), whether TestFlight is counted, and which open Sentry issues were seen that day, with a button to open each in Sentry. When no open issue lines up (it was resolved or archived) it says so and tells you where to look.

**Added**
- `CrashDay.likelyIssues` (Core) matches open crash issues of the app to a day by their first and last seen days (App Hangs, Cron and uptime issues left out); the Sentry add-on now also sends `last_seen` and `users` per issue; `InfoModel.links` shows buttons in a detail card. Tests: `CrashDayTests`.

## 1.8.9 (build 213), 12 Dec 2026

**In plain English**
- **The Stability card no longer shows the old TestFlight numbers.** After 1.8.7 the app kept showing "59 crashes yesterday in 149 sessions" for Body Vitals: that was the old mixed TestFlight+production row, and the Sentry add-on skipped the corrected production-only row for the same day as a duplicate until the next calendar day. The add-on now stores production-only rows under their own key, so every recent day is re-read at once.
- **Colour matches the rule:** the Stability card is red only when the app really needs fixing (the shared `CrashFree` rule); a few crashes in production are amber, none green.

**Fixed**
- Sentry add-on `crash.daily` dedupe key now ends in `-p` (production) or `-pt` (production + TestFlight), so a change of scope is never ignored as a duplicate. `PortalPages` Stability card tints by `CrashFree.apps(...).needsFixing`.

## 1.8.8 (build 212), 12 Dec 2026

**In plain English**
- **A stale "Needs your OK" request clears itself.** A Rejection Shield fix parked while a version was in Prepare for Submission stayed in "Needs your OK" after that version went to review or live (Body Vitals 4.2.3 showed one for over a day). The app now skips it itself on the next refresh (recorded as skipped by "hmunmawi"); nothing in App Store Connect is touched.

**Fixed and added**
- **`ShieldExpiry`** decides when a parked `shield-fix` is out of date (the newest `release.check` for its version is no longer `PREPARE_FOR_SUBMISSION`); `ShieldPrep.expireStale` runs it on every refresh and `AppModel.expire` skips the request. Tests: `ShieldExpiryTests`.

## 1.8.7 (build 211), 12 Dec 2026

**In plain English**
- **The crash-free number no longer cries wolf.** It was the lowest single app on the lowest single day, and any crashed session turned the health card red ("1 needs fixing · Crash-free 60.4%"). That figure was one TestFlight tester's relaunch loop (58 sessions from one person in 42 minutes). Now one shared rule counts **production sessions only**, as a rate over the **last 7 complete days**, and an app needs fixing only when it is below 98% on at least 40 sessions **and** at least 2 different people crashed. A lower figure on too few sessions or one person is a grey note, never red.
- **No Mac-job noise from Sentry.** Sentry Cron (job check-in) issues are hidden unless you switch them on in the Sentry add-on settings; crashes and website uptime always show.

**Fixed and added**
- **`CrashFree` (Core)** is the single rule behind the health card, the Health tile, the overview tile and chart, and Today's crash worry (`apps`, `overall`, `trend`, `needsFixing`, `isNote`); the newest row of an app and day wins, today is excluded, days outside the 7 are dropped.
- **Sentry add-on:** sessions are read with `environment=production` (new toggle *Also count TestFlight sessions*, off); each day also carries `users` and `crashed_users` (Sentry `count_unique(user)` / `crash_free_rate(user)`) and the environments it covers; open issues skip Cron / `monitor_check_in` issues unless the new toggle *Also show Sentry Cron monitor issues* is on.
- Tests: `CrashFreeTests` (the real 11 Dec case with TestFlight mixed in and production only, a real multi-person drop, one crash in 500 sessions, too few sessions, today and old days, the trend); the Today test now uses a real drop.

## 1.8.6 (build 210), 11 Dec 2026

**In plain English**
- **Old problems now clear themselves, everywhere.** A red failure or amber "needs a look" row for a job that was deleted, retired or switched off, or that works again, disappears on every screen at once. A website-down row clears when that site reports it is back up. 1.8.5 had missed the Today card.

**Fixed and added**
- **One decision point:** `JobFailures.withoutRecovered` now decides what is still open for failures, "needs a look" rows (`needingLook` takes launchd states and routine ids) and website-down rows (`SiteStatus.stillDown`); the Today card passes the routines list too (the 1.8.5 gap). A test fails the build if a screen reads these rows without the shared check.
- **Self-healing:** `JobFailures.retirements` finds open rows whose job is provably gone (routines or launchd list read and not empty); the app stores one internal `job.retired` note per row (idempotent), which closes it for every reader. A newer failure always shows again. `site.up` (from a script) closes `site.down` for the same app.
- Tests: `StaleRowsTests` (every row type against deleted, retired, off, recovered, failing again, unreadable).

## 1.8.5 (build 209), 11 Dec 2026

**In plain English**
- **A deleted routine no longer stays red either.** 1.8.4 cleared removed Mac jobs; a routine you deleted after it failed still showed on the Mac jobs card and under "Needs fixing" for a day. It now disappears as soon as the routine is gone.

**Fixed**
- **Deleted routines:** `JobFailures.stillFailing` takes the ids of the routines that still exist and drops a `job.failed` event whose `routine` is no longer among them (an empty list is ignored). `HealthCheck.stillFailing` passes `MyRoutines.read()`. Test: `deletedRoutineFailureIsNotTodaysWorry`.

## 1.8.4 (build 208), 11 Dec 2026

**In plain English**
- **A Mac job you removed no longer stays red.** If a job failed and you then retired or deleted it, the Mac jobs card kept saying it failed for a whole day. It now clears as soon as Hmunmawi sees the job is gone.

**Fixed**
- **Retired jobs:** `JobFailures.stillFailing` dropped a `job.failed` event only on a later success or a launchd state other than `failed`; a label launchd no longer lists matched neither, so the failure lingered for its 24-hour window. A failure is now dropped when launchd was read after it and the label is absent from a non-empty reading (an empty reading proves nothing and keeps it). Test: `retiredMacJobIsNotTodaysWorry`.

## 1.8.3 (build 207), 10 Dec 2026

**In plain English**
- **A held X unfollows plan tells you where to resume.** The message now says Settings → Jobs → View list, where Resume really is.
- **`hm guide` lists every critical action.** `deals-prepare-pr` was missing from its "always asks the owner" list, and the request-limits row now mentions Cloudflare Workers requests.

**Also in this update (from 1.8.2, published a few hours earlier)**
- **X unfollows is now a proper feature for everyone.** You choose what it unfollows (people who don't follow you back, or a number of accounts at random), how many a day, who it never touches, and your most recent follows are protected. It never turns itself on and asks every time you switch it on.
- **See what it did.** A list screen shows who it unfollowed, who is next, who it skipped and why, and your Keep list; the status says Running, Paused, Held or Complete.
- **Far fewer leftover Safari tabs.** Hmunmawi found and closed tabs that X and Zoho jobs used to leave behind, and the old cleanup that never worked now does. A tab it can't tell from yours is shown with a Close button, never guessed at.
- Paused Mac jobs stay on the Automations timeline as a **Paused** row with their Resume button. The full technical notes for 1.8.2 are in its own section below.

**Fixed**
- **Held message:** `XUnfollow.stop` and the runner's note named "Automations → X unfollows" as the place to press Resume; the plan is resumed from Settings → Jobs → View list.
- **Agent guide text:** `AgentGuide.text` (`hm guide`) now lists `deals-prepare-pr` among the critical actions that always wait for the owner (as `alwaysAskCommands` already did), and the `quota-list` row mentions Cloudflare Workers requests (as the command already returned them).
- Comments that still said "Rebuild list" now say what the app does today.

## 1.8.2 (build 206), 10 Dec 2026

**In plain English**
- **X unfollows is now a proper feature for everyone.** You choose what it unfollows (people who don't follow you back, or a number of accounts at random), how many a day, who it never touches, and your most recent follows are protected. It never turns itself on and asks every time you switch it on.
- **See what it did.** A list screen shows who it unfollowed, who is next, who it skipped and why, and your Keep list; the status says Running, Paused, Held or Complete.
- **Far fewer leftover Safari tabs.** Hmunmawi found and closed tabs that X and Zoho jobs used to leave behind, and the old cleanup that never worked now does. A tab it can't tell from yours is shown with a Close button, never guessed at.

**Added**
- **X unfollows plan:** `XUnfollowPlan` (criteria `non-followbacks` / `random`, random count 1-500, mutuals off unless asked, 10 a day by default, `protect_recent` default 50, a validated Keep list); `XUnfollowStartSheet` (read the Following list, "Try 3 (no unfollow)" must pass, then Start) and `XUnfollowsView` (Done / Next up / Skipped / Keep, status chip, progress, Pause/Resume, new plan, "Bring in progress" by handle). Status `Not started / Running / Paused / Held / Complete`; `completedAt` is stamped once and sends one message.
- **`hm unfollow-status` / `hm unfollow-list`** (read only). An agent can still only pause, or resume a plan the owner paused.
- **Leftover Safari tabs:** `SafariTabLedger` (a note of every opened tab, shared with the hub scripts), `SafariAuto.sweepLedger`, and a "Leftover Safari tabs" card on Automations for tabs that can't be told from yours.
- **Paused Mac jobs stay on the Automations timeline** as a "Paused" row with their Resume button (they used to disappear).

**Fixed**
- **Leftover X and Zoho tabs:** `SafariAuto.actScript` finds a tab and acts in one Safari call, finds it by window and position when the page wiped its `window.name` (X's profile page does) and tags it again; a tab that could not be found keeps its note so a later sweep can try again.
- **The leftover sweep never ran:** its listing used `tab` inside `tell application "Safari"`, which is not a tab character, so no line parsed; it now uses `(ASCII character 9)` (same fix in the hub's `safari_tabs.py`).
- **Following list on X's new page:** read in a visible tab, scrolled a screen at a time while keeping the rows seen so far (X draws about 20 rows and drops the rest); a background tab only sees the first few.
- **No background list building:** the first run no longer reads X by itself; the list is only read when you press Start or Rebuild.

## 1.8.1 (build 205), 10 Dec 2026

**In plain English**
- **Your X numbers work again.** X redesigned its pages and every X read stopped; Hmunmawi now reads what the page shows, so Read now, reply ideas and the Following list come back.
- **Gentler on your X account.** Hmunmawi opens X as rarely as it can: not at all when another reader already refreshed your numbers, and never again right after a failed read.
- **Your Apple Developer renewal date works for everyone.** Type it once on Automations and the Health page, the menu bar and your expiry alerts all follow it; after you renew, set the new date there.

**Added**
- **Developer membership date for every user:** `MembershipDate` (Core) picks the date typed in the Expiry watchdog over a feed date; the Health row, the Developer account panel and the portal summary use it; the Expiry card shows "no date saved" until you save one (it used to show a made-up date a year away) and notes where to set the new date after a renewal.
- **Spacing between X reads:** `XSafariReader.freshOtherFile` skips the app's own read when another X file was written in the last 6 hours (`Read now` always reads).
- **Position fallback for a tab whose tag a page clears:** `SafariAuto.Tab.js(_:allowed:)` / `close(allowed:)` find the tab by its window and place, only while it is on an allowed address and the Safari lock is held (X's profile page clears `window.name`).

**Fixed**
- **X reads after X's Dec 2026 redesign (no `#react-root`, no `data-testid`):** `XNative.storeJS` now reads the drawn page (engagement row, text, id; time from the post id; followers and following links); replies are told apart with the Posts tab (`XNative.classify`) and each read is merged into the previous X file (`XNative.merge`, `posts(fromFile:)`), because a background tab only draws the newest posts.
- **Reply ideas and the Following list on the new page:** `XSafariFinds.searchJS` / `followingJS` and `XUnfollow.followingScrollJS` read the drawn rows ("Unfollow @name", "Follows you"); a row they cannot read counts as a follow-back.
- **Automatic unfollows on the new profile page:** `XUnfollow.probeJS`, `clickFollowingJS`, `confirmJS` and `ariaMenuJS` use the tab title, the "Account menu" button, the plain text "Follows you" and the profile's own "Unfollow @handle" button; the confirm button is pressed only in a dialog that opens with exactly that account's name; accounts are listed by handle (the page shows no user ids); big accounts (50,000+ followers) are skipped on the profile page, where the count is shown. Tested live on one account (unfollow and follow back).

## 1.8.0 (build 204), 9 Dec 2026

**In plain English**
- **Simpler 3-step setup for your first iOS app:** Setup puts App Store Connect keys in one clear card, treats Vendor Number as optional for free apps, and keeps optional website/script add-ons tucked out of the way until you need them.
- **Accurate post-release crash-free rates:** "How vX.Y.Z did" cards now match App Store Connect instead of over-counting days when Apple revises a report.
- **Better AI agent onboarding and docs:** New Quickstart and Agent Setup guides with setup screenshots and a `hm doctor` health check let Claude Code, Cursor, or Codex verify setup in one command.

**Added**
- **1-App Quickstart & AI Agent Setup docs with diagrams and screenshots:** added `docs/QUICKSTART.md`, `docs/AGENT-SETUP.md`, Mermaid onboarding/handoff diagrams, 5 clean-profile screenshots under `docs/images/setup/`, top-of-README Quickstart callout, and `hm doctor` / redacted install prompts in `.github/ISSUE_TEMPLATE/bug_report.yml`.
- **Two-layer release notes rule:** documented mandatory `**In plain English**` summaries alongside technical `**Added**`/`**Fixed**` sections in `docs/RELEASING.md` while keeping `Resources/WhatsNew.json` and `CHANGELOG.md` in sync.
- **`hm doctor` CLI check & structured `hm status` fields:** added read-only `hm doctor` command across `AgentBridge` and `hmunmawi-cli`, machine-readable `missing_fields` + `next_step` hints in `hm status`, synced `docs/HM-COMMANDS.md`, and updated `MCPToolListTests`.
- **Progressive disclosure in Settings & Apps:** collapsed secondary website/social/workspace connections behind `"More connections"` in `SettingsView`, hid the 1-app chip bar in `TodayStory`, added a `"Sample data"` pill in `TodayStory`, and surfaced an App Store fallback note in `FrontPage` `ReachStory`.

**Fixed**
- **Inflated post-release crash-free session counts:** deduplicated `crash.daily`, `revenue.daily`, and `subscription.events` by day (newest `(occurredAt, id)` wins) in `ReleaseReport.make()` (`SubscriptionTruth.swift`) and labelled the crash-free footnote `(app-wide)`, verified by `releaseReportDeduplicatesRevisedCrashDays()` in `SubscriptionTruthTests`.
- **3-step onboarding & free-app friendliness:** streamlined `SetupFlow` to 3 steps (`Welcome`, `App Store Connect`, `Alerts & Preview`), kept `filesAndFolders` permission optional when pasting keys directly (synced with `PRIVACY.md`), and showed `no_vendor` as an informational note for free apps instead of failing checks.
- **First-run defaults & clean 1-app state:** stopped Launch #2 from seeding `imessage` rules when neither `imessage` nor `ntfy` is configured (`AppModel`), moved `ProjectStore.shared.suggest` after `NativeApps.snapshots`, gated unconfigured `HealthCheck` rows (`Crash-free`, `Mac jobs`, `Website`), seeded non-ASC starter `Routines` (`site-watch`, `post-drafts`, `outreach-replies`) off on Day 1, and removed hardcoded owner defaults in `MoneyPlan`, `ReleaseSubscribersApp`, and `ReleaseSubscribersSheet`.

## 1.7.27 (build 203), 8 Dec 2026

**Fixed**
- **Search Health startup visibility:** load `search_health.json` inside `SearchHealthStore.init()` and render a zero-height placeholder in `SearchHealthCard` when no site report is loaded yet so the 60-second `.task` refresh loop stays mounted (`SearchHealthCard.swift`).

## 1.7.26 (build 202), 8 Dec 2026

**Fixed**
- **Search Health status clarity and timestamps:** stop painting still-open, deferred, queued, or running Search Health fixes green (`shFixStatusTint` shows green only when `recheck` is `"cleared"`), and show the fix timestamp (`fixStatus.lineWithTime`) on open issues in `SearchHealthDetail` (`SearchHealthCard.swift`).
- **Safe Safari fix tab tracking across redirects:** tag Search Health Safari tabs via `window.name` (`SafariFix.newTag` / `openScript` / `urlScript` / `closeScript`) instead of relying solely on window/tab index, and extend sign-in redirect polling to 30 seconds (`SearchHealth.swift`, `SearchHealthCard.swift`).

## 1.7.25 (build 201), 7 Dec 2026

**Added**
- **One-click `Approve` in the Menu Bar panel:** waiting items in `MenuBarPanel` now include an inline `Approve` button (`model.approve(w.job)`) so pending approvals can be cleared without opening the Log window.
- **Self-healing App Store webhook drift recovery:** classified drift failures into transient, delivery-failed, and permanent cases (`AscWebhookSync.runDriftWithRecovery`), retrying transient errors once after settling, auto-syncing failed deliveries at most once per day, re-checking hourly after failures instead of locking out for 24 hours, aligning `LivePurchases.catchUpAfterWake()` with `AppModel`'s 20-second wake settle window, and logging recoveries as `heal.asc.webhooks`.

**Fixed**
- **Wake-time App Store Connect `HTTP 401` and stale Health status:** backdated ASC JWT `iat` by `30s` (`exp = issuedAt + 1140`) in `AppStoreConnectToken.make()` to absorb wake clock skew, wired `ascWebhookReport?.at` into `AppModel.refreshOnce()`'s `eventsSignature`, and updated `HealthCheck.ascWebhooksCheck` to show `"Auth error"`, `"Offline"`, or `"Check failed"` instead of `"Not checked"`.
- **Idle subprocess churn and main-thread `launchctl` stalls:** throttled `PlaybookActionStore.refreshFromHub()` behind a `300s` cooldown and skipped hub/outreach subprocess syncs in Demo, read-only, and unit-test modes; moved `JobControl.launchctl` off `@MainActor` onto `Task.detached`; attached `FileHandle.nullDevice` to `standardInput` across `JobControl`, `AppModel.healIfNeeded`, and `Backups.run`; and resolved three `#NoUsage` warnings in `LivePurchases`.
- **Today animations and card clarity:** replaced per-row `Task.sleep` allocations in `Glass` `Arrival` with pure SwiftUI `.onAppear` animation delays, trimmed `Cinema.OpeningTitle` duration from `~3.0s` to `~1.1s`, moved `StoryCards.noteShown` out of `FrontPage.headline` `body` into `.task(id:)`, and tucked static definitions behind `InfoTip` on `StoryColumn` (`MoneyStory`, `ReachStory`, `HealthStory`).

## 1.7.24 (build 200), 7 Dec 2026

**Added**
- **Two-finger horizontal trackpad swipe between tabs:** swipe left or right across the main window to switch between Today, Apps, Log, and Automations (`TrackpadSwipeHandler` in `MainView.swift`).

**Fixed**
- **Tab switching and expanded list performance:** added an `mtime`-based in-memory cache for `Outreach.items()` so SwiftUI renders no longer re-read and re-parse `outreach.json` on every switch, kept only the active tab in the AppKit layout tree, and wrapped expanded **Listings** and **Outreach follow-ups** lists in bounded `ScrollView` + `LazyVStack` containers.
- **Outreach ordering, detail clipping, and Settings `ESC`:** newest outreach entries now appear first in both `OutreachEditor` and **Log → Listings**, long URLs in `ListingDetail` truncate cleanly instead of clipping the sheet edges, and pressing `ESC` now dismisses **Settings**.
- **Clearer Next steps and non-blocking `Save`/`Approve`:** deduplicated repeated status lines, renamed **Copy brief** / **Not useful** to **Copy prompt** / **Hide 30d** with tooltips, and moved `checkNowIfReady` into a background `Task` in `AppModel.save` so **Approve** / **Save** never spin waiting on multi-minute polls.
- **Tighter `Find my key` filtering:** narrowed App Store Connect `Issuer ID` and `Key ID` hints, excluded `*Safe Storage*` Keychain entries, and excluded `AuthKey_SIWA_*` keys from `.p8` matches.

## 1.7.23 (build 199), 5 Dec 2026

**Fixed**
- **Crash on the App Store webhook connection:** the keep-alive ping's callback could fire twice (for example when the socket was cancelled just after a ping), and the second resume of its checked continuation quit the app (`AscWebhookStream.sendTransportPing`, 5 Dec 2026). Only the first answer now counts.
- **An ntfy alert that got HTTP 429 was lost:** alerts are tried once, so a rate-limited ntfy send (after its three quick tries) was marked failed and never sent; the daily sales report held over quiet hours missed ntfy on 2 and 5 Dec 2026. A 429 means nothing was sent, so such an alert now gets up to 6 tries 5 minutes apart. Other failures are still tried once.

## 1.7.22 (build 198), 4 Dec 2026

**Added**
- **Zoho Mail through Claude (MCP):** a new mail source, `zoho-mcp`. The reply watch reads Zoho Mail through Claude Code's Zoho Mail MCP connection (one short Haiku run about every 30 minutes, only Zoho's mail tools allowed), and an approved send is checked against the approved text before it goes out. Your Safari login stays as the fallback while Claude is paused, limited or the connection needs signing in. A workspace's `zoho_mail_mcp` switch shows in Settings → Jobs.

## 1.7.21 (build 197), 3 Dec 2026

**Added**
- **Failing checks on your website's repository:** with a GitHub repository set, the Vercel (0.1.1) and Cloudflare (0.3.2) connections also read the newest 50 workflow runs (`GET /repos/{owner}/{repo}/actions/runs`) and add `checks_read` and `checks_red` to `deploy.snapshot`. For each workflow and branch the newest finished run decides; only the production branch and branches with an open pull request count (GitHub lists a run's pull requests only while they are open, so a merged or closed branch never stays red). **Watch my services** tells each failing check once per commit and once when it stops failing (`checks=0` switches this part off; it never breaks quiet hours). A private repository needs Actions: Read on the connection's GitHub token; when GitHub refuses, it says so once. `hm services` lists the failing checks for agents. Shared rules: `RepoChecks` (HmunmawiPluginKit) and `RepoCheckWatch` (HmunmawiCore), with tests.

**Fixed**
- **Watch my services form:** its explanation named only the Sentry and Vercel connections; it now names Cloudflare too, which also reports deploys and checks. A timing test (`probeWaitReturnsAsSoonAsDone`) no longer depends on how fast the CI runner is.

## 1.7.20 (build 196), 3 Dec 2026

**Added**
- **App Store webhook failures reach your phone:** a failed webhook sync or daily drift check now raises an `asc.webhooks.failed` event, and a new rule, **App Store webhooks stop working** (`tpl-asc-webhooks-failed`, added once, iMessage and ntfy when set up, at most every 6 hours), sends it to iMessage and ntfy as well as the red **App Store webhooks** check and the Mac alert. No secret is in the event.
- **Shared App Store Connect budget:** Hmunmawi and the workspace scripts share `~/Library/Application Support/Hmunmawi/asc-budget.json`. Apple's `X-Rate-Limit` (`user-hour-lim` / `user-hour-rem`) is recorded by both; a 429 (until Retry-After, else an hour) or fewer than max(50, limit/10) requests left pauses both, so one side can't spend the hour for the other (3 Dec 2026: the hub used all 3,500 requests and Hmunmawi's checks hit 429).

**Fixed**
- **ntfy 429:** a rate-limited ntfy push waits as long as Retry-After asks (at most 15 seconds) and sends again, up to 3 tries, so one 429 neither loses the alert nor turns ntfy red. The ntfy health check treats a 429 as reachable.
- **Job retries and Apple's hourly limit:** a Mac job whose log ends with `ASC_PAUSED_UNTIL=<time>` (only Apple's hourly limit stopped it) gets one retry a minute after that time, or none when its next slot comes first, instead of retries at 1, 5, 15 and 30 minutes, which reran the full App Store refresh four times on 3 Dec 2026.
- **`Hmunmawi --hook-relay-probe` held the main thread for 60 seconds:** its wait loop never stopped after the probe finished (64.8 s for a probe that answered at once). It now returns as soon as the probe is done (60-second cap kept).

## 1.7.19 (build 195), 2 Dec 2026

**Changed**
- **App Store stage alerts skip quiet hours:** `release.stage` (in review, approved, sent back, live) and `release.rejected` alerts are no longer parked until quiet hours end. The iMessage and ntfy jobs are queued at once and the Mac banner goes out at once (the Build kind switch, pause and the window-in-front rule still apply). Every other alert keeps the quiet-hours behaviour.

**Added**
- **App Store Connect webhooks follow the worker's secret:** whenever Hmunmawi sends `ASC_WEBHOOK_SECRET` to its webhook worker (deploy or Update worker), it sets the same secret on every App Store Connect webhook whose URL is the worker's `/asc` address (`PATCH /v1/webhooks/{id}`), pings each (`POST /v1/webhookPings`) and reads the delivery back (`GET /v1/webhooks/{id}/deliveries`). A failed update, ping or delivery shows as a red **App Store webhooks** check (and the Mac "needs fixing" alert) instead of webhooks silently going quiet (1 Dec 2026). A daily read-only check of the newest delivery per webhook does the same. `Hmunmawi --asc-webhooks-sync` and `--asc-webhooks-check` run them from Terminal. The secret is never logged or printed. After a worker update the sync waits 15 seconds, counts only deliveries made after its own ping, and pings a refused webhook once more after 20 seconds, because Cloudflare can serve the previous secret for a few seconds (build 193 showed two false failures on this Mac). A refused delivery names Apple's HTTP status.
- **The App Store webhook secret is permanent:** it is made once at first setup, kept in the Keychain and reused by every deploy, **Update worker**, automatic worker update and webhook sync; nothing rotates it. Before, a Keychain read that failed for a moment (for example after a signing change) made and saved a brand-new secret, which the next deploy sent to the worker while Apple's webhooks kept the old one. Now a secret that exists but can't be read stops the deploy or sync and changes nothing; a new one is made only when none exists at all. A secret you reset yourself is still put on Apple's webhooks automatically.

## 1.7.18 (build 192), 2 Dec 2026

**Fixed**
- **App Store stage alerts fire when a version is approved or goes live:** the stage event now uses the upcoming version's state, or the live version's state when that version has just become Ready for Distribution. A bad parse had put the version id in `previous_state` and left `state` and `version` empty, so the live and approved rules never matched (Body Vitals 4.2.0 on 2 Dec 2026). The same mapping is used after a regular check and after a webhook-triggered re-read.

## 1.7.17 (build 191), 1 Dec 2026

**Added**
- **The Apps launch track stays current while a version is on its way:** a slim, read-only re-read of that app runs about every minute while a build is processing, a build was just uploaded, or the version is waiting, in review, or pending release; every 15 minutes while a version is otherwise in progress; every hour when it is quiet; every 3 hours when parked. Sales, reviews and Rejection Shield stay on the hourly check. A webhook, bringing the app to the front, or tidy/submit also triggers a slim re-read (debounced). Each app shows "Checked … ago", separate from "Build N · uploaded …". If a check fails, the last good reading stays and the line says it could not refresh.
- **Confirmed stage changes can notify this Mac and your phone:** after a slim re-read, a `release.stage` event can show a Mac banner (the existing Build kind) and, when you have iMessage or ntfy set up, a message for in review, approved, sent back, or live. Waiting for review stays on this Mac unless you switch it on in Settings. Raw webhook pings are no longer posted as Mac notifications.
- **The official daily sales report is accepted from the App Store Connect add-on**, including a complete report already on disk in the two-day Pacific window, so a day that was read but not announced (30 Nov 2026 on this Mac) can still be sent once. The ingest key and the claim file prevent a second send. The workspace hub poller stays as a claim-coordinated fallback.

**Changed**
- **App Store Connect quota is remembered across launches** and a slim check waits 15 minutes when little of the hourly budget remains or Apple has just said there were too many requests.
- **Webhooks for version state, build processing and external TestFlight** are the ones the worker already accepts. Settings no longer ask you to paste a create request in App Store Connect; the address and secret remain visible if you need them.

## 1.7.16 (build 190), 1 Dec 2026

**Fixed**
- **The whole listing row opens the detail:** a single or double click anywhere on the row — including empty space — opens it, in the Log card, the expanded list, and Outreach.
- **Listing links are the exact Hmunmawi page, or none:** a generic homepage, a thanks page, or a submit form is not stored as the listing URL. Until a public page exists, the row shows “No public page yet”.
- **The Listings expand control stays on screen:** the collapsed card shows 9 rows plus “And N more”, so the control is no longer below the fold of the default Log window.
- **A listing with no public page no longer looks like a live Open listing button:** the action is disabled and secondary, and “No public page yet” is shown next to it. “Follow-up sent” stays on one line.
- **X numbers read (and other Safari-lock jobs) retry with a persisted backoff:** 1, 5, 15 and 30 minutes, stopping at the next scheduled slot, and surviving relaunch. SafariBusy or a closed tab is a soft failure: the last good x/native.json is kept while it is under about 6 hours old, no failure card is shown during retries, and one notice appears only after the retry budget is used up. A success clears it.

**Added**
- **Listing rows open a detail view, and “And N more” expands the full list:** Click a listing on the Log page or in Outreach to see its status, dates, notes, and link, with Open listing and Copy link (including from the right-click menu). Missing fields are labelled, never blank. “And N more” under Listings and Outreach follow-ups expands the rest of the list.
- **Next steps run on Auto and show what has been done, planned, and waited on:** Each step shows a short activity line and names a real waiter when one is recorded — a local Mac job, a Claude Team session or weekly limit (with the reset time), the cloud AI/credit job, or site PR checks and Google data lag. Store-page Next steps, ads and prices stay advice. the India storefront's suggestions stay English-only. Store suggestions are not written to App Store Connect and have no Approve flow. Done asks what you actually did.

**Changed**
- **Per-kind Auto or Ask me in Settings → Next steps:** Auto is the default. You can switch a kind to Ask me later. Store pages stay advice only, with no Auto or Approve flow.
- **Store-page Next steps are suggestions only:** they never appear in Needs your OK, and Hmunmawi never drafts, writes, or submits in App Store Connect. Each store step shows the finding, one suggestion, and “Suggestion only, nothing changes in App Store Connect.” Advice-only steps have no Done button.
- **A Next step shows one current waiter:** earlier waiters are not repeated, and the system marks a title rewrite Done when it is live (no “Mark Done when the new title is live”).

## 1.7.15 (build 186), 1 Dec 2026

**Fixed**
- **The menu bar panel no longer floats over the app window or its sheets:** The window-style menu bar extra stayed open when the main window or a sheet such as Outreach came forward, unless you had pressed Open inside the panel itself. It now closes whenever one of Hmunmawi's own windows or sheets becomes key or is clicked, the same as a normal menu. Connection status dots in the panel no longer use a hover tooltip that covered the Latest rows underneath.

**Changed**
- **New-level insight titles now include the average and the latest figure (`InsightEngine.newLevel`):** A settled level reads as “averaging about 155, 162 today,” for every metric, including rolling-window measures.

**Added**
- **Directory listings stay visible with their status in Outreach and on the Log page:** The Listings & forms filter keeps submitted, merged, listed, and rejected rows (not only open submissions). The Log page shows the same list. GitHub list PR rows are refreshed by the existing Outreach replies job via `gh` (merged or closed), with no new LaunchAgent.
- **Menu bar screenshots in the README:** A real Mac menu bar popover shot now sits near the top of the README, with matching directory images in `docs/images/`.
- **Mac test before publish is enforced:** `publish-release.sh` refuses unless a signed-off `build/mac-test-<version>.record` matches the exact zip (version, build, sha256) after a thorough coordinating-Mac install and test. Documented in AGENTS.md, CLAUDE.md, `.cursor/rules`, CONTRIBUTING.md, and docs/RELEASING.md.

## 1.7.14 (build 184), 1 Dec 2026

**Fixed**
- **Stale user LaunchAgents whose program is missing are cleared on launch (`StaleLaunchAgents`):** If a job in `~/Library/LaunchAgents` points at a program that is no longer on this Mac, Hmunmawi boots it out and removes the leftover plist so it stops failing at login.

**Added**
- **Automatic GitHub Announcements for qualifying releases (`publish-release.sh`):** Opens a linked Announcements discussion for minor and major releases, and for feature patches when no announcement was posted in the last 48 hours. Overrides and a fail-safe skip keep the release itself unblocked.

## 1.7.13 (build 183), 30 Nov 2026

**Fixed**
- **Daily sales report date headers now follow your Mac's local time zone (`OfficialSalesReport`):** Replaced the hardcoded time zone in `OfficialSalesReport` and `revenue.daily` alerts with `TimeZone.current`, so every user sees Apple's Pacific report day in their own local time zone.

## 1.7.12 (build 182), 30 Nov 2026

**Added**
- **Official daily Units, Sales, Proceeds, and country alerts (`OfficialSalesReport`, `Sales`, `Rules`):** Parses gross Sales (`Customer Price × Units`) alongside Units, Proceeds, and per-app country counts from Apple's official daily App Store Connect reports using the same FX rules, adds a default iMessage and push rule with local time-zone date headers and lock-screen-safe formatting, and coordinates a shared claim file so Hmunmawi and external scripts never double-alert the same day.

## 1.7.11 (build 181), 29 Nov 2026

**Fixed**
- **The app could quit on reopen while laying out card grids (`EqualRowsGrid`):** SwiftUI often proposes an unbounded (infinite or nil) width on the first layout pass. The grid converted that into a column count with `Int(_:)`, which traps on infinity, NaN, or values outside `Int`. Opening 1.7.10 after a close could hit that immediately (`EXC_BREAKPOINT` in `EqualRowsGrid.rows`). Widths are now sanitized to a finite range, column and cell math never pass a non-finite value to `Int(_:)`, and empty or full-width rows are guarded.

## 1.7.10 (build 180), 29 Nov 2026

**Fixed**
- **A declined refund was stored and counted as a refund (`PaymentMoment`, `Store`):** Apple's `REFUND_DECLINED` means the refund did not go through and the sale was kept, but older rows were saved as `revenue.refund`. Opening 1.7.10 reclassifies those rows (and any other payment row whose notification type or label now maps to a different kind). A free trial that arrives as a `SUBSCRIBED` or `ONE_TIME_CHARGE` notification is stored as `revenue.free`, like the labelled feed already did.
- **The menu bar called a cancellation a refund (`MenuBarFacts`):** today's headline counted `revenue.cancelled` as a refund. It now counts only real refunds. A declined or reversed refund is no longer tinted as a loss; a declined refund is a good outcome in findings too.
- **The App Store connection could drop the latest per-unit proceeds in the same hour (`Sales`):** `money.portal` was stored once an hour (`INSERT OR IGNORE`), so when Apple's report arrived later in that hour the new unit table and 7-day total were ignored. The key now also includes the total and the size of the unit table, so a mid-hour update is kept and the live MRR estimate can value purchases it already has a proceeds row for.
- **Payday & profit jumped to the next fiscal month before Apple had paid the one before (`MoneyPlan`, `PayoutForecast`, `MoneyScene`):** when a new Apple fiscal month had started (29 Nov is day 1 of December) but the month-before-last was still unpaid (October, paid ≈ 3 Dec), Next Apple payday showed November and Last payout marked unpaid October as already paid. Next payday is now the earliest unpaid fiscal month, and Last payout is the latest month whose pay date is already in the past.
- **A disconnected add-on could leave stale cards on an app page and on Today (`SnapshotVisibility`):** snapshots from a service you disconnected (for example Vercel) stayed in the cache and still appeared. Those rows are hidden; built-in, live and sample sources stay.
- **Payday & profit used the unpaid month's official report as this month's forecast (`MoneyPlan`):** on day 1 of fiscal December, Next Apple payday correctly stayed on unpaid October, but "This month, if it keeps up" and "Really yours, this month" also showed October's ₹24,770. The December forecast now uses November's actual pace (₹7,382), and Apple's official figure is used for the forecast only when it is actually November's report.
- **Section cards could overflow into the card beside them (`Sections`, `EqualRowsGrid`, `Kit`):** a Blog posts table and a 4-figure row (Lily Tours pulse) painted past the card edge. Table-bearing and 4-figure cards now take a full row, figures wrap when the card is narrow, and card contents are clipped to their bounds.
- **Claude Team's weekly limit was hidden behind the 5-hour session (`UsageWatch`, `AIPolicyPauseCard`):** the usage file already had the week at 100% and the session at 22%, but the card showed only the session ("22%, resets in 3 hours") and AI job pause said jobs were running. The higher, blocking window is the one shown, and both the pause card and the menu bar say jobs wait when that window is at 100%.

## 1.7.9 (build 179), 29 Nov 2026

**Fixed**
- **The App Store connection could not reach the second exchange-rate source (`manifest.json` hosts):** 1.7.8 made the add-on ask `open.er-api.com` for currencies the European Central Bank lacks (RUB, CLP, KZT, NGN, PEN, PKR, VND), but its manifest only allowed Apple and Frankfurter, so those days stayed partial. The host is now allowed (add-on 0.3.1; macOS asks for one OK because its permissions changed) and a test fails if the add-on ever calls a host its manifest does not list.

**New**
- **The Money card includes the latest purchases, not only Apple's report (`LiveEarnings`):** Apple's daily report lags about two days (reports are in Pacific Time and ready by 8 a.m. PT the next day). The card now shows 14 days to today: Apple's reported net through the report's newest day plus a live estimate for the days after it, built from the live purchase notifications (Production only, each notification once, refunds taken off). A notification carries the customer's price, so it is valued only with what Apple actually paid per unit for that product and currency (learned from Apple's own sales rows); a product or currency not seen yet is shown as "waiting for Apple's report", never guessed, and gross is never mixed into the net. The footer shows the reported part, the live part, an as-of time and the known limits (commission 70 to 85 percent after a year of paid service, tax per country, trials turning paid are not signalled by Apple).
- **MRR now (`MRRLive`, `SubscriptionMath`):** between Apple's reports the paying-subscriber count and MRR follow the live notifications (a paid subscription adds one, an expiry removes one) and say they are a live estimate; anything that can't be valued is counted as "+ N not valued". The footer also says how many subscriptions have auto-renew switched off but are still active until they expire, and notes when weekly plans are more than half of MRR.

**Changed**
- The gross figure is labelled "customer price incl. tax" (Apple's Customer Price includes tax), the 90-day range is labelled "trend, not a forecast", and a subscription whose currency has no rate or whose duration is unknown is no longer silently counted as zero.

## 1.7.8 (build 178), 29 Nov 2026

**Fixed**
- **The Money card always said "14-day earnings", whatever its number covered (`MoneyWindow`):** it could show a sender's 7-day or whole-history snapshot under that label, and it never added up the real 14 days because it read the 9-day event list. It now adds up the 14 calendar days ending at the newest report day, from Apple's daily rows, and states the window it really used and an "as of" date; a snapshot is used only when the rows can't cover the window, and then with the days its own label states. The "since last look" change disappears when the window or source changes, so a change of window can no longer look like money.
- **A payment in a currency without an exchange rate is never silently dropped or frozen:** currencies the European Central Bank doesn't publish (for example RUB) are converted from a second free source at today's rate and marked as an estimate; if that fails the day is flagged partial and read again an hour later instead of being cached as complete. Unconverted amounts are counted in "+ N payments not converted", the digest and the Money plan.
- **One-time repair:** days cached by earlier versions with an amount left out are read again once (sales-day files and backfill marks are cleared on first start); older months show "partial" until the re-read finishes.
- **One rule for two senders:** for a day reported by both the App Store connection and a script feed, Apple's row wins, then the newest.
- **Exchange rates refresh every day while the app stays open** and say "rates of <date>" when they are more than 3 days old; a display currency without a rate is refused.
- **Display:** zero-decimal currencies never show ".00", a non-zero amount never shows as 0, and the headline says gross (refunds taken off) versus net after Apple's cut.

## 1.7.7 (build 177), 29 Nov 2026

**Fixed**
- **A disconnected connection no longer comes back as "isn't working" hours later (`SystemStatus.make`):** Health decided a connection was disconnected from the `plugin.keys_removed` log entry, but it only reads the latest 400 log entries, so a Disconnect was forgotten after a few hours of normal activity and Vercel showed "isn't working" again (Needs attention). It now uses the saved Disconnect mark (`HMDisconnectedConnections`), and the log entry only covers a Disconnect from before the mark existed. Test: `theSavedMarkKeepsItQuietAfterTheLogEntryScrollsOut`.

## 1.7.6 (build 176), 29 Nov 2026

**Fixed**
- **A disconnected connection stops waking up (`Engine.pollDuePlugins`):** Vercel, disconnected after the move to Cloudflare, still started every few minutes only to log "not set up". A connection you disconnected is now skipped until you save a key again.
- **Cloudflare card: GitHub token search and permission text (`KeyFinder`, `AddOns/cloudflare` 0.3.1):** Find my key on the Cloudflare card's GitHub token field searched Cloudflare words; it now looks for GitHub keys (`GITHUB_TOKEN`, `GH_TOKEN`). The API token hint now lists all four permissions the card uses (Zone Analytics and Zone read, Account Analytics read, Workers Scripts read).
- **Disconnect no longer freezes the window for a moment (`AppModel.forget`):** the Keychain and file clean-up ran on the main thread (0.3 to 0.5 s each time). It now runs in the background. A stack sample of the app during the 11:30 burst of routines showed the main thread idle (99.7 %), so the half-hour start is not the cause and nothing was changed there.

## 1.7.5 (build 175), 29 Nov 2026

**Fixed**
- **A key is no longer taken for the wrong service (`KeyFinder.autoSafe`, `firstAutoValue`):** The Vercel auto-setup picked the first file key that matched Find my key's broad words (TOKEN, API_KEY) and, on 29 Nov 2026, took `ANTHROPIC_API_KEY` for a Vercel token and sent it to api.vercel.com (403) twice. An automatic pick now needs a key named for that service (`VERCEL_TOKEN`, `GITHUB_TOKEN`, `GH_TOKEN`); the broad words still fill the list you choose from by hand.
- **Disconnect forgets where the key came from (`SecretSourceCatalog.remove`, `AppModel.forget`):** The recovery catalog kept the file a key was imported from after Disconnect. Tests: `autoFillOnlyTakesKeysNamedForTheService`, `catalogForgetsASourceOnDisconnect`.

## 1.7.4 (build 174), 29 Nov 2026

**Fixed**
- **Disconnect now sticks (`DisconnectedConnections`, `AppModel.forget`, `SecretRebinder`):** On 29 Nov 2026 pressing Disconnect on Vercel was undone within a second. The key recovery (the launch pass, the background pass and the read-time rebind) re-imports every missing key that has a saved source, by design, so a rebuilt or re-signed copy keeps working, and `autoConfigureVercelIfNeeded` re-saved Vercel's token from local sources. Disconnect now marks the connection (`HMDisconnectedConnections`), deletes the typed-key file in `~/.config/hmunmawi/keys`, and the automatic recovery and the Vercel auto-setup skip a marked connection. Saving a key again (typed, or picked with Find my key then Save) clears the mark.
- **Disconnect no longer logs a removal that did not happen (`AppModel.forget`):** A Keychain item made by a differently signed copy cannot be deleted without a prompt, and the delete is silent, yet the audit said `plugin.keys_removed`. Disconnect now checks that the keys are gone; if macOS kept any, it says so in plain words (remove them in Keychain Access), logs `plugin.keys_remove_failed`, and leaves the connection connected. Tests: `aDisconnectedConnectionIsNotRebuiltFromItsFile`, `removingATypedKeyFileDeletesIt`.

## 1.7.3 (build 173), 29 Nov 2026

**Added**
- **Cloudflare deploy status (`AddOns/cloudflare`, `CloudflareDeploy`, `DeployWatch`):** Name your Worker (and optionally the GitHub repository and branch) in Settings → Connections → Cloudflare and Hmunmawi checks every 15 minutes whether production runs your branch's newest commit, using the same `deploy.snapshot` Vercel sends. It reads `GET /accounts/{account}/workers/scripts/{script}/deployments` (newest first) and GitHub's newest commit; the commit production runs comes from the deploy message when it holds one (`wrangler deploy --message "$GITHUB_SHA"`), otherwise a deploy made after the commit counts as running it. A commit that never got deployed raises one warning that points to the GitHub Actions run; Cloudflare's connection is read only, so no Redeploy is parked (`DeployWatch.Snapshot.canRedeploy`). Visitors still refresh every 3 hours, and the new settings are validated as typed. The Vercel connection is unchanged. Tests: `CloudflareDeployTests`.
- **Cloudflare Workers requests today (`AddOns/cloudflare` 0.3.0, `CloudflareQuota`, `QuotaLedger.set`, `AppModel.syncPluginQuotas`):** The free Workers plan allows 100,000 requests a day (resets 00:00 UTC; past it visitors get Error 1027). Every 15 minutes the Cloudflare connection sums today's requests across every Worker of the account (GraphQL `workersInvocationsAdaptive`) and the number shows in Usage beside App Store Connect and the AI meters ("x of 100,000 requests left today"), with the usual 80% warning (Settings → General → Alerts). A key without Account → Account Analytics → Read shows "Can't read Workers requests" in plain words, never a made-up zero; a reading older than 2 hours or past its reset is dropped. `hm quota-list` includes it. Tests: `CloudflareQuotaTests`.

**Fixed**
- **Disconnect no longer turns Health red (`SystemStatus.make`):** Pressing Disconnect deletes a connection's keys but leaves it approved, and an approved connection with missing keys counted as "isn't working", so Today's Health went red for a service you had switched off on purpose (for example Vercel after moving a site). A connection disconnected on purpose (`plugin.keys_removed`) is now simply not connected: not counted, not broken. A key that vanishes any other way still shows as broken. Test: `DisconnectedAddOnTests`.

## 1.7.2 (build 172), 29 Nov 2026

**Fixed**
- **Hover numbers on the Today cards (`TrendChart`, `FrontPage`):** The small charts on Money, Reach and Health had hit testing switched off so a click opened the card, which also removed hover. A new `hoverOnly` mode tracks the pointer with `onContinuousHover` (no gesture), so each bar shows its value and date while clicks still reach the card. Labels stay inside the chart (`overflowResolution` fit) on a small backing; Health shows `%` and starts its scale just under the lowest day (`zoomFlat`, bars drawn from that floor) so small dips are visible.
- **Next payment matched Payday & profit (`MoneyScene.NextPayment`):** It used calendar months + 45 days ("by 16 Dec") while Payday used Apple's fiscal calendar + 33 days ("≈ 3 Dec"). It now uses `AppleFiscal` months and the 33-day pattern; "should have arrived" still waits for Apple's 45-day limit. Its amount is labelled as the daily-sales estimate (Payday shows Apple's exact finance report).
- **Today card wording (`FrontPage`):** Money, Reach and Health say which line is the big number and which is the bars; Health names the one thing to look at instead of "listed below".
- **Payday & profit (`MoneyPlan`, `AIAccounts`, `docs/AI-AND-COSTS.md`):** "Costs paid so far" is now "From your pocket so far" (prepaid API credits aren't money out of your pocket); with no costs, "Really yours" says the whole forecast is yours instead of repeating "forecast − ₹0".
- **AI & subscriptions (`UsageWatch`):** A reading counts as old only 30 minutes after its reset (no amber "old reading" a minute after a reset); a meter at 100% says jobs that use it wait for the reset; plans quiet for over 14 days (e.g. a plan you cancelled) are dropped instead of listed forever.
- **AI job pause (`AIPolicyDisplay`, `AIPolicyPauseCard`):** Plain status ("AI jobs are running (not paused)") and a one-line caption.
- **Weekly story & findings (`WeeklyStory`, `Insights`):** No "All channels:" prefix; rolling-window findings read "about 1,200 for 3–9 Mar" instead of "in recent readings (latest …)".
- **Log (`Pages.ActivityPage`, `Dashboard.ActivityText`):** Steps grouped under day headings (Today, Yesterday, weekday + date) with the time only on each row; `routine.ran` and add-on ids shown in plain words ("Routine ran · your routines", "Mac action · Mac jobs — checked the Mac jobs").
- **Apps page (`PortalPages`, `Sections`, `TrendChart`):** Installs say they are Apple's usage sample (not the 14-day downloads); a Sessions figure fills the row; percentage tables (Versions) get share bars across the card; chart dates use the label colour (they showed in accent blue).
- **Automations (`AutomationExtras`):** Empty days say "Nothing weekly"; chips drop a repeated "(Sunday 09:30)" from titles.
- **Toolbar (`MainView`, `Status`):** The tab switch is wider so "Automations" isn't cramped; hovering the status pill lists what needs a look.
- **Vercel visitors card (`AddOns/vercel`):** A project with Web Analytics on but no visits in 28 days now says the site probably doesn't load Vercel's analytics script, and sends no Visitors figure, instead of three zeros that read as "nobody came".
- **Journey (`FlowMap`):** "Saw an app" reads "% of visitors, via your site", since most downloads come straight from App Store search.

Hmunmawi still does everything it did in 1.7.1. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).
- **Unsubscribe replies were never seen (`MailWatch`, `ReleaseSubscriberMailMatch`):** Zoho changed its message-read call, so the old `md.do?msgId=…&mode=view` answered 404 and no reply body was ever read; a subscriber who replied just "unsubscribe" stayed on the list. The reader now uses the account id from the page and the numeric message id (a collapsed conversation is "t" plus the latest message id), still read-only, with the old call as fallback, and `extractZohoBody` understands the new `[1, {"mdata": {"CONTENT": …}}]` shape. The quote cut-off now also recognises "a scris", "schrieb", "a écrit", "escribió", "ha scritto" and Outlook-style headers, so the quoted opt-out line in a non-English reply no longer counts as the reply. Tests: `replyInAnotherLanguageWithQuotedOptOutLineIsJudgedOnItsOwnWords`, `zohoBodyReadsTheCurrentAndOlderResponseShapes`.

## 1.7.1 (build 171), 28 Nov 2026

**Improved**
- **All pinned X items & X Articles (`XNative`, `XFileNumbers`, `XSafariReader`, `PortalPages`, `PortalExtra`, `SettingsView`):** Updated `XNative.storeJS` and `XNative.parse` to collect all `pinned_tweet_ids_str` (`pinned_ids`), updated `XNative.glance` and `XFileNumbers.glance` to emit and validate `pinned_items` and `articles` (all X Articles sorted newest first, alongside `pinned` and `latest_article` for backwards compatibility), and updated `PortalPages.xGlance` and `PortalExtra.xRows` to display every pinned item and X Article deduplicated by URL.
- **Tests & Docs (`XNativeTests`, `docs/X-FILE.md`, `docs/X-SETUP.md`, `docs/X-TECHNICAL.md`):** Added `tracksAllPinnedItemsAndAllArticles()` and synced X glance documentation.

Hmunmawi still does everything it did in 1.7.0. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.7.0 (build 170), 28 Nov 2026

**Added**
- **Deal & Directory Launches (`DealListings`, `DealListingsApp`, `DealListingsView`, `OfferCodesView`, `Pages`, `AppModel`, `AgentBridge`):** Added built-in free directory catalog (`Indie App Sales`, `Indie Goodies`, `Rare Big Deal`, `Awesome BFCM`, and Mac-only `Apps.Deals`) with platform filtering, pure-Swift schema/date/quota validation, off-main-actor `HEAD`-first `URLSession` (`200 OK`) & `ImageIO` (`>= 128px`) pre-flight checks with a 10-minute URL cache, 1-click self-serve copy blocks, gated `deal.pr` / `deal.email` approval rows in **Log → Needs your OK** (using `--depth 1` shallow clones), a zero-lag `ETag` (`304 Not Modified`) background PR watcher, a dedicated **Live Listed Links** copy panel, and `hm deals-list` / `hm deals-links` / `hm deals-prepare-pr` CLI & MCP tools.
- **Native-only dependency rule (`AGENTS.md`):** Codified that Hmunmawi uses Apple native frameworks and libraries (plus existing pinned `Sparkle 2.10.1`) with zero `npm`/Node or unapproved third-party packages.

Hmunmawi still does everything it did in 1.6.4. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.6.4 (build 164), 27 Nov 2026

**Fixed**
- **Waiting draft edits & Save draft state (`AppModel`, `Pages`):** Updated `AppModel.refreshOnce()` to compare `job.updatedAt` and `job.payload` when refreshing `waiting`, and updated `AppModel.approve(_:)` to fetch the latest `waiting_approval` job by ID from the store before sending `outreach.send`, `release.notify`, or `review.reply` jobs so stale SwiftUI closures never send pre-edit text. Added dirty-state tracking (`hasUnsavedChanges`) to `OutreachWaitingRow`, `ReleaseNotifyWaitingRow`, and `ReviewReplyWaitingRow` so **Save draft** disables itself after saving until edited again, and **Send** / **Send batch** / **Post reply** auto-save any unsaved inline edits first.
- **Regression test (`ReleaseSubscribersAppTests`):** Added `approveUsesSavedDraftEvenWhenPassedStaleJobValue()`.

Hmunmawi still does everything it did in 1.6.3. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.6.3 (build 163), 27 Nov 2026

**Improved**
- **Agent guide & documentation sync (`AgentBridge`, `README`, `AGENTS`, `docs/`):** Updated `AgentGuide.commands` (`hm guide`) for `services` (`is_hang`, `is_aggregate`, triage priority order) and `usage` (`stale`, `problem`) to match [docs/HM-COMMANDS.md](docs/HM-COMMANDS.md), aligned `outreach-send` and `review-reply` docs, refreshed sample and selectively blurred screenshots across [README.md](README.md) and [docs/GUIDE.md](docs/GUIDE.md), clarified strictly read-only Sentry boundaries in [PRIVACY.md](PRIVACY.md) and [SECURITY.md](SECURITY.md), and removed all personal location/schedule references from [AGENTS.md](AGENTS.md) and [README.md](README.md).

Hmunmawi still does everything it did in 1.6.2. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.6.2 (build 162), 27 Nov 2026

**Fixed & Improved**
- **Release date timezone alignment & Story ranking (`SubscriptionTruthView`, `StoryBoard`, `FrontPage`, `FlowMap`):** Converted App Store lookup UTC release timestamps into local calendar days via `ReleaseDates.dayString(fromISO:timeZone:)` so `ReleaseReportPart` and `ReleaseTimelinePart` always agree on the go-live date, calibrated declared rating-floor notices below live subscriber/revenue drops in `StoryBoard.declaredScore(for:)`, clarified `Money` and `Reach` chart sub-labels (`"Subscribers paying right now (4 weeks)"`, `"First-time App Store downloads a day (all apps)"`), and replaced the clipped rolling transition on `StepTile` so wide currency values in `Your journey` never truncate.
- **Exhausted grants & stale AI usage detection (`UsageWatch`, `AgentBridge`):** Added `Credits.isExhaustedGrant(_:left:)` to exclude depleted non-monthly credit grants from `"running hot"` and summarize them in a muted `"Finished grants: ..."` line, and added `"stale": Bool` plus stale/at-limit `"problem"` strings in `AgentBridge.usageRow(_:now:)` for `hm usage` and MCP `hm_read usage`.
- **Live-version freeze context & read-only Sentry triage (`FatalFreezes`, `ServiceWatch`, `PortalPages`, `AgentBridge`):** Updated `FreezeSummary.lines(for:liveVersion:)` to label freezes confined to older releases (including `; 0 on live <version>`), added read-only `SentryIssues` triage classification/ranking (`isHangTitle`, `isAggregate`, `sortedForTriage`) so `hm services` ranks real crashes/uptime issues ahead of hangs and `mac-jobs-ok` aggregate rollups, and added a read-only **Copy brief for Claude** button in `Stability` while keeping active Sentry resolution/archival with local Claude sessions.
- **Regression tests & E2E script (`TelemetryPolishTests`, `e2e_audit_snapshot.py`):** Added 6 unit tests covering date conversion, StoryBoard priority ranking, retired grants, stale usage rows, freeze live-version annotation, and Sentry triage ordering, and updated `e2e_audit_snapshot.py` paths, certificate check logic, and UI matchers.

Hmunmawi still does everything it did in 1.6.1. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.6.1 (build 161), 27 Nov 2026

**Improved**
- **Today & Story ranking, app labels & baseline deltas (`StoryBoard`, `TodayStory`, `Insights`):** Unified `rankedWorries` across `StoryBoard` and the morning story headline, ranked revenue and subscriber drops above routine declared items and review-drought notices, added clear app badges and channel icons (`magnifyingglass`, `globe`, `play.rectangle.fill`, `bubble.left.and.text.bubble.fill`) to finding rows, and surfaced baseline percent deltas cleanly.
- **Automation timeline hover, future slots & Dark Mode clarity (`AutomationDay`, `AutomationsPage`):** Replaced 1D clamped bead lanes with collision-free 2D bead placement (`layoutBeads`, up to 7 vertical lanes plus offset columns) so every `12 am` dot is individually hoverable, added 2D nearest-dot hover (`hoveredID`) with an instant floating job callout pill synced to the detail card, gated future `JobLists` slots today (`slotAt > date`) so scheduled afternoon/evening runs stay `"Later today"` instead of `"Ran"`, and boosted Dark Mode contrast across sky beads, `DotKey`, and `LivingFlow`.
- **Outreach detail wrapping & README clarity (`OutreachSheet`, `FlowLayoutRow`, `README`):** Reused `FlowLayoutRow` to wrap checkboxes and `DatePicker` pairs in `OutreachDetail`, removed middle/line-limit truncation on campaign and suggestion links so full URLs remain visible and selectable, and updated [README.md](README.md) headlines to reflect outcomes across both Apple apps and website projects.

Hmunmawi still does everything it did in 1.6.0. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.6.0 (build 160), 26 Nov 2026

**New**
- **Smart Setup, Keychain recovery & zero-touch Vercel discovery (`SecretRebinder`, `KeyFinder`, `VercelDetector`):** Find my key discovers and auto-rebinds `vercel/apiToken` (including local Vercel CLI `auth.json` and `vercel.env`), `vercel/githubToken` (`gh` CLI Keychain extraction), and all AI provider keys (`claude`, `openai`, `gemini`, `openrouter`, `groq`, `mistral`). On launch and via **Auto-fill** in Settings → Connections, `VercelDetector` automatically fetches Vercel teams, projects, custom domains mapped to Hmunmawi project members, GitHub repos, and production branches via the Vercel API and local repo checkouts. Added built-in pricing tables for OpenAI, Gemini, and Groq, an optional toggle to allow unpriced models, comma-separated multi-project Vercel polling with project-matched redeploys, and optional AI polish for Weekly Digest (enforcing `Wording.rules` and strictly forbidding developer-location leaks).
- **Customer Release Notifications (`ReleaseSubscribers`, `ReleaseSubscribersSheet`):** Integrated release-update subscriber management in **Apps → Notify Subscribers** with per-app opt-in lists, CSV/text import, live App Store Connect release detection and What's New snapshots, editable batch drafts in `Log → Waiting` (`release.notify`) with spam/wording/location lint, Mail DNS checks, **Send test**, per-recipient resume checkpointing, automatic unsubscribe/bounce mail detection with 1-click Undo, and matching `subscribers-list`, `subscribers-add`, `subscribers-remove`, and `release-notify-draft` CLI/MCP tools.
- **Smart Outreach, Zoho Safari Compose & Sign-In Handling (`SMTPClient`, `MailSender`, `ZohoSafariAuth`, `AppStorePitchExtract`):** Outreach bookkeeping updates replies, bounces, declines, and opt-outs automatically with 1-click Undo (`AutoApplied`), guards against self-authored reply misattribution (`ReplyMatch.isOwn`) and purges self-authored threads, enforces do-not-contact / embargo / 1-follow-up-per-outlet / patch-release repitch guards, extracts outcome-led highlights and correlations from live App Store Connect descriptions without unsolicited promo/coupon/lifetime codes (attaching a reserved code only when a reply explicitly asks), separates **Awaiting reply** emails from **Listings & forms**, adds a **Draft email** action in `Outreach`, supports editable approve-to-send over TLS/STARTTLS SMTP (ports 465/587; port 25 refused) or Zoho Mail Safari compose (including automatic sign-in redirect handling via `ZohoSafariAuth` and **Open Zoho Mail in Safari** in Setup), and shows rotating progress spinners and inline card error banners across `Log`, `Today`, and `Outreach`.
- **Smart Autopilot & workflow polish (`AgentPolicy`, `ShieldChecklist`, `ReviewDrafter`):** Added an HMAC-signed `Smart Autopilot (recommended)` tier in Settings → Rules → Agents (`|smart|1`), explicit `alwaysAsk` owner-only gates (`submit`, `vercel.redeploy`, `python-repair`, `outreach-send`, `release-notify-draft`, `review-reply`, `set-key`, `remove-*`, `publish`, scripts), `hm approve` CLI refusal for critical/external jobs, proactive Ready to submit checklist (`Fix X reversible`) on Rejection Shield, exact build-number `ShieldPrep` cards, proactive open review reply drafting into `Log → Waiting` (`review.reply`), 1-click Autopilot nudges on eligible rules, Next steps task brief copying (`Copy brief`), batched `set-key` Waiting cards with inline non-secret previews and auto-pruning of superseded setup items, and `Approve all non-critical` (skipping every critical `alwaysAsk` job).
- **Community setup:** Added GitHub Discussions categories, `.github/SUPPORT.md`, `.github/FUNDING.yml`, subtle **Sponsor on GitHub** link in Settings → About, updated `CONTRIBUTING.md`, issue template chooser links, and `scripts/github-settings.sh` (`has_discussions=true`).

Hmunmawi still does everything it did in 1.5.9. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.5.9 (build 159), 24 Nov 2026

**New**
- **Replay a sale’s moment.** Right-click a purchase on Today, or choose Replay last purchase animation in the menu bar panel (also under View in the menu bar), to play that payment’s animation again. It uses the real row: no extra entry, no notification, and no change to your numbers. The moment is drawn above an open story card, so a replay from a purchase row is visible while you are looking at Purchases. Reduce Motion still turns it off.
- **Every payment gets its own moment.** Free trials, introductory offers, refunds and the other payment events now show in the purchases list, and each plays a short moment of its own (a count-up for paid sales and renewals, a gift moment for free trials and intro offers, a quieter one for refunds and billing). The ticker at the top of Today follows the same events. Payment notifications that were previously dropped (redeemed offers, plan changes, refund reversals, failed renewals, price increases, and the rest) are stored too.

**Fixed**
- **A sale that arrived while you were away still plays when you come back.** If Hmunmawi wasn’t in front when a payment arrived, the moment is kept and plays when you bring the window forward, instead of being skipped once more than a few minutes had passed.
- **The menu bar’s Latest list shows every payment.** Free trials, intro offers and the other payment kinds now appear there, same as Purchases and the ticker (today’s sales count is still only paid sales and renewals). Choosing Replay last purchase animation closes the panel first and brings the main window forward, so the moment is never hidden behind the panel.

Hmunmawi still does everything it did in 1.5.8. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.5.8 (build 158), 22 Nov 2026

**Fixed**
- **No more "lost its tab" and no leftover Safari tabs.** Every Safari job of the app (X unfollows, the X numbers and reply reads, the Zoho Mail reader, the Payouts fill and the offer-code import) now goes through one helper, `SafariAuto`: jobs take turns on one lock file (`safari.lock` in Hmunmawi's folder), each opens its own tab and tags it as soon as the page has loaded (inside one AppleScript call that closes the tab itself if the page never loads), finds it again only by that tag and never by its position, and closes it on every path. Tabs with an old tag of ours (or an older mark), left by a run that was killed, are closed at the start of the next one. Before, X unfollows could stop for the day with "lost its tab" when another job added or closed a tab at the same moment, and the Payouts fill and the offer-code import left the tab they had opened.
- **A lost tab no longer stops X unfollows for the day.** The account is tried again with a fresh tab (it still counts towards the "different accounts failing in a row" stop); Safari being busy with another job only delays the next try.

Your own tabs are never closed. Only tabs on a few known hosts are asked for their tag name when leftovers are swept. Format for your own scripts: [Your private workspace](docs/PRIVATE-WORKSPACE.md#scripts-that-use-safari).

Hmunmawi still does everything it did in 1.5.7. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.5.7 (build 157), 21 Nov 2026

**New**
- **"Needs a look" from your scripts.** A script-feed event `job.attention` shows as an amber **Needs a look** item instead of a red failure: counted in the health pill, listed in Today's Health card and timeline, and sent by the new rule "A script says something needs a look" (at most once a day). A `routine.ok` or `job.finished` for the same job clears it. Format: [Script feed](docs/SCRIPT-FEED.md#needs-a-look-amber-not-a-failure).

Hmunmawi still does everything it did in 1.5.6. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.5.6 (build 156), 21 Nov 2026

**Fixed**
- Live sales is in **Settings → General**. The What's new buttons for the live-sales changes, the worker message in Live sales and the docs (Guide, relay doc, Security, capability list) said Connections; they now point to General.

Hmunmawi still does everything it did in 1.5.5. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.5.5 (build 155), 21 Nov 2026

**Fixed**
- **A new token when Cloudflare refuses the saved one.** When the last update of your webhook worker was refused (no access, or the token sees no account), Live sales says so and shows a token field with **Update worker**, instead of offering only the saved token again.
- Start here's first row no longer has an "Open Today" button (it already shows on Today).

Hmunmawi still does everything it did in 1.5.4. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.5.4 (build 154), 21 Nov 2026

**New**
- **What changed, in plain words.** The update window shows the notes of this version and the four before it, and after an update Today shows a one-time **What's new** card: what is new since the version you last used, a line or two each, with a button to the screen it is on (for example Settings → Jobs). **Got it** puts it away. A fresh install shows a short **Start here** instead.
- One source for both: `Resources/WhatsNew.json`. `release.sh` stops before building when a version has no notes and after building when the feed item has none.

Hmunmawi still does everything it did in 1.5.3. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.5.3 (build 153), 21 Nov 2026

**Fixed**
- **Updating a worker with a token scoped to one account.** A Cloudflare token that can edit Workers and KV in one account but can't list accounts made the update stop with "That token can't see a Cloudflare account". Hmunmawi now uses the account the worker was deployed to (Cloudflare still refuses the upload if that's wrong).
- A newer app build gets one more automatic try at updating an older worker (still one try per build, never a loop), so this fix reaches setups where 1.5.2's try failed.

Hmunmawi still does everything it did in 1.5.2. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.5.2 (build 152), 21 Nov 2026

**Safer**
- **Worker fixes now reach existing setups.** The Cloudflare workers Hmunmawi deploys report a code version (`code_version` at `/asc/capabilities`). When the webhook worker in your account is older than the app's, Hmunmawi updates it at start with the Cloudflare token you saved, keeping its address, store and relay key, and checks the new version. One try per version: a failure is said plainly in Live sales and never retried in a loop. This brings 1.5.1's live-sales protections (only your own apps, nothing over 64 KB) to workers set up before.

**New**
- **Update worker** next to Remove in Settings → General → Live sales, for the webhook worker and for a purchase worker you deployed from the app (with a token field when none is saved).

**Docs**
- Guide pictures of Settings retaken with the grouped sidebar (and a new one of Settings → Jobs with Set up…), in dark mode. New diagrams: how an agent's request is decided (Guide) and how the worker stays up to date (live-sales relay doc). Capability list, README, ROUTINES, the private-workspace AGENTS starter and AGENTS.md (new worker-version rule) follow 1.5.1 and 1.5.2.

Hmunmawi still does everything it did in 1.5.1: the daily answer, Apple apps with the Rejection Shield, live sales, websites and search with Search health, social (YouTube Shorts, Instagram Reels and carousels, Reddit, Discord and X: tracked, planned and reminded, never posted for you, with post drafts, reply ideas and opt-in automatic X unfollows), job switches, service watch, link and Python checks, publishing, outreach and mail, crashes and self-healing, money and offer codes, alerts, AI limits, share and show, Your extras, and autopilot with approval. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.5.1 (build 151), 21 Nov 2026

**Safer**
- **Python repair:** only folders with a `pyvenv.cfg` count as Python environments (a folder with just a `bin/`, such as `~/go` or `~/.cargo`, is never shown as broken or repaired), an agent's edit of a "Check my workspace Python" routine turns automatic repair back to asking, and an automatic repair is logged as the routine's, not yours.
- **Agent badges:** once you have made a badge, an agent without one always waits for your OK, even in Full Autopilot, so it can't dodge an "ask" rule by leaving its badge out.
- **Mac jobs:** agents can schedule only your own Mac jobs (the same prefix check as `job-run`, never `com.apple.*`); a routine that starts a Mac job needs "Run or pause Mac jobs"; only you can change the Mac jobs prefixes.
- **Web checks** (link check, outreach check) read at most their size limit while downloading, give up after 30 seconds, and never follow a redirect to this Mac or your own network. Links to local addresses are skipped.
- **Fixed time zone** set by an agent now needs "Run or change routines" (it moves every routine's time).
- **Live sales:** the worker takes nothing until your app names are set (Hmunmawi asks for them before it deploys) and refuses bodies over 64 KB. Redeploy from Settings → General → Live sales to get it.
- The owner settings and key-folder environment variables only work in test profiles.

**Better**
- **Settings sidebar** is grouped the way System Settings is: General and Menu bar; Connections, Projects and Jobs; Rules and Permissions; Publish and Backups; About.
- **Settings → Jobs:** each "Run by Hmunmawi" job that isn't set up has a **Set up…** button that opens its routine form.
- **Settings → General:** Owner extras lists only what one person can have; what an owner settings file sets among Your extras shows there once.
- **Settings → Rules:** Full Autopilot's button says **Turn On…**.
- **Today:** a worry is never coloured green; the Money card's change says what it measures ("14-day earnings, −₹520 since last look"); the Health card's sentence is about its big number (crash-free sessions) and what needs a look moves to the line under it. A long change line goes under the number instead of being cut off.

**Fixed**
- `plan-remove` is offered by the MCP `hm_change` tool (it was refused); the MCP tool lists are now built from the same command lists, and `mail-status` and `wall-plan` are read-only tools. A test keeps every guide command reachable over MCP.
- Agent guide: `ai-pause-set` / `ai-pause-clear` need "routines" (as the app checks), `lint-text` points to Settings → General, the Zoho reader to Settings → Connections → Outreach replies, `mail-status` names Zoho too, routines are added under Automations → +, and the settings table shows each setting's permission.
- Docs: PRIVACY.md describes the Zoho reader as one of Your extras and lists only the true owner extras; two broken links fixed; the `x_unfollows` switch key is documented.

Hmunmawi still does everything it did in 1.5.0: the daily answer, Apple apps with the Rejection Shield, live sales, websites and search with Search health, social (YouTube Shorts, Instagram Reels and carousels, Reddit, Discord and X: tracked, planned and reminded, never posted for you, with post drafts, reply ideas and opt-in automatic X unfollows), job switches, service watch, link and Python checks, publishing, outreach and mail, crashes and self-healing, money and offer codes, alerts, AI limits, share and show, Your extras, and autopilot with approval. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.5.0 (build 150), 21 Nov 2026

**New**
- **Your extras** (Settings → General). Things that used to need a hand-made owner settings file are now there for everyone, set in the app, by an agent or by your private workspace: a **workspace folder** (Find my key looks in it and Settings → Jobs finds its switch file), a **key folder** and a **repositories folder** for Find my key, the **AI job pause card** for your own AI runner, the **Zoho Mail reader** (through your Safari login, for Zoho plans without IMAP), **X numbers from a file** and a **fixed time zone** for every date in the app. Each row says whether it is on and where that comes from.
- **Workspace extras file.** Put `config/hmunmawi-extras.json` in your workspace folder (`key_folder`, `repos_folder`, `ai_pause_card`, `zoho_mail`, `x_file`, `time_zone`; relative paths are inside the workspace) and the extras switch on by themselves. A choice made in Settings wins over the file; a broken file is named and switches nothing on. Recipe: [Your extras from your workspace](docs/PRIVATE-WORKSPACE.md#your-extras-from-your-workspace).
- Agents: `hm extras` (read only; also `extras` in state.json) lists every extra with its state, value, source and whether an agent may set it; `hm set key=extras.workspace|extras.key_folder|extras.repos_folder|extras.ai_pause_card|extras.zoho_mail|extras.time_zone` changes one (`none` clears). Folders and the Zoho reader need the Connections permission. Extras an owner settings file sets, and owner-only ones, are refused.

**Fixed**
- A fixed time zone now applies to every time the app shows. Before, some labels (such as the quiet-hours pickers) still used the Mac's own zone while "today" used the fixed one. It changes nothing when the fixed zone is the Mac's own.
- Settings guide pictures show the new Settings sidebar.

**Stays owner-only (and why)**
- The **Keychain-prompt watcher** is built into the app on the Mac that makes it, with a script that is not in the repo; the published, notarized app can't carry anyone's own script, so it is listed but never in a public build. Running Safari steps through another program, the owner's own AI-pause script, typed keys kept in recovery files and Wall of Apps welcome drafts also stay owner-only: each runs a program of the owner's, keeps keys outside the Keychain, or is the maintainer's job.

**Unchanged**
- An owner settings file (`owner.json`) still wins over everything, so a Mac that has one behaves exactly as before; its Owner extras list is unchanged. A key folder is only read when you press Find my key; it never becomes an automatic key source.

Hmunmawi still does everything it did in 1.4.1: the daily answer, Apple apps with the Rejection Shield, live sales, websites and search with Search health, social (YouTube Shorts, Instagram Reels and carousels, Reddit, Discord and X: tracked, planned and reminded, never posted for you, with post drafts, reply ideas and opt-in automatic X unfollows), job switches, service watch, link and Python checks, publishing, outreach and mail, crashes and self-healing, money and offer codes, alerts, AI limits, share and show, and autopilot with approval. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.4.1 (build 141), 21 Nov 2026

**Fixed**
- **Settings shows every pane again.** With ten panes, the Settings toolbar ran out of room and hid the last ones (Permissions, Publish, Backups, About) behind a ">>" menu. Settings now lists its panes in a sidebar, like System Settings, so all ten are always in view at any window size. Nothing moved inside the panes.
- `hm set settings.tab` now also opens Menu bar, Publish and Backups (it only knew seven panes).

Hmunmawi still does everything it did in 1.4.0: the daily answer, Apple apps with the Rejection Shield, live sales, websites and search with Search health, social (YouTube Shorts, Instagram Reels and carousels, Reddit, Discord and X: tracked, planned and reminded, never posted for you, with post drafts, reply ideas and opt-in automatic X unfollows), job switches, service watch, link and Python checks, publishing, outreach and mail, crashes and self-healing, money and offer codes, alerts, AI limits, share and show, and autopilot with approval. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.4.0 (build 140), 20 Nov 2026

**New**
- **Watch my services** (routine, Automations → +). Every 15 minutes it reads what the Sentry and Vercel connections found. Each new open Sentry problem comes as one plain sentence (a new crash, a website Sentry Uptime saw down, a job Sentry Crons saw late), and again when it closes; the first read only remembers, so connecting never floods you. When a website's production doesn't run its branch's newest commit (no deploy started after 10 minutes, or the build failed or ran over 30 minutes), it tells you once per commit and puts a **Redeploy** in Log → Waiting. Nothing deploys until you approve it.
- **Vercel connection.** Visitors and page views from Vercel Web Analytics (every 3 hours, a card on the Reach page), and every 15 minutes which commit production runs and whether your branch (read from GitHub; a read-only token only for a private repo) has a newer one. Its one action, Redeploy, runs only after your OK and is refused if the branch moved on since you approved.
- **Mac-alive heartbeat (Sentry)** (routine). A check-in to a Sentry Crons monitor every 5 to 60 minutes; Sentry makes the monitor from the first check-in. When check-ins stop because the Mac is asleep, off or Hmunmawi isn't running, Sentry tells you by its own email or app. Optional: report "error" while a Mac job Hmunmawi watches is failing.
- **Check links on my site** (routine, weekly by default). Reads your sitemap (up to 200 pages, 50 by default), checks up to 400 outside links four at a time, and calls a link dead only after two runs in a row found it gone (404, 410 or no such site); sites that block checkers or are briefly down never count. App Store links are checked with Apple's public lookup. New dead links are told once, with the page they're on. It never edits your site.
- **Check my workspace Python** (routine). Finds the Python environments your script routines and Mac jobs run with, tells you once when an upgrade broke one (with the exact fix), and keeps each working one's package list. **Repair…** keeps the old folder as `<name>.broken-<date>`, makes a fresh one and reinstalls the packages. Automatic repair is a switch only you can turn on.
- **Words I never use** (Settings → General). One word, phrase or `re:` pattern per line, with an optional reason. Post drafts and reply ideas that use one are skipped, the AI that refills your bank is told to avoid them, and scripts and agents check any text or file with `hm lint-text`.
- **Topics and "Never about" for post drafts**, and "Never about" for reply ideas. Topics now match from the start of a word ("health" matches "HealthKit", "ai" no longer matches "said").
- **Check before adding** in the outreach editor and `hm outreach-check`: is the page there, an email or contact form, paid-only wording, its language, and is the outlet already on your list (same name, website or address). `hm outreach-add` takes `url=` and `contact=` and answers `duplicate_of` for a likely duplicate (it still saves).
- **Plans and trials** in the expiry watchdog (and `hm plan-add`): a trial that ends or a plan that renews, reminded like a certificate.
- **Keep this Mac awake for routines** (Settings → General; Off, While plugged in, Always; off by default). Stops idle sleep while Hmunmawi runs; the screen still sleeps and a closed lid still sleeps the Mac. Agents: `hm set key=mac.keep_awake`.
- **Next steps: pages nobody clicks.** A page Google shows on its first page 100+ times in 28 days with under half your site's own click rate is suggested for a new title and description. Marked Done, its clicks are compared 14 days later, even after it stops showing as a suggestion (this now works for search-query steps too).
- New agent commands: `services`, `deploy-redeploy` and `python-repair` (both always wait for the owner), `links-dead`, `lint-text`, `outreach-check`, `python-check`, `plan-list`, `plan-add`, `plan-remove`.

**Changed**
- **Settings → Jobs → Run by Hmunmawi** lists every job Hmunmawi runs for you (X unfollows, Watch my services, the heartbeat, link and Python checks), with "Not set up" or an on/off switch.
- **Key watch** can also tell you when a connection hasn't worked for a day for any reason (on when you add a key-watch routine in the app; switch it on in older ones).
- **Sentry connection 0.2.0:** checks every 30 minutes and, with the token's `event:read` scope, reads your open issues; without that scope the crash numbers arrive as before.
- **Search Console** reads 50 pages with their average position (the Google detail still shows the top 10).

**Docs**
- Capability list, README, guide, routines, hm commands, add-ons, privacy, security, X setup and the private workspace guide updated; new diagram "How Watch my services works". New workspace recipes: checked plan steps, search titles with a ledger, a claims check in your PR gate, keeping your workspace in step with GitHub, Sentry uptime monitors.

Hmunmawi still does everything it did in 1.3.0: the daily answer, Apple apps with the Rejection Shield, live sales, websites and search with Search health, social (YouTube Shorts, Instagram Reels and carousels, Reddit, Discord and X: tracked, planned and reminded, never posted for you, with post drafts, reply ideas and opt-in automatic X unfollows), job switches, publishing, outreach and mail, crashes and self-healing, money and offer codes, alerts, AI limits, share and show, and autopilot with approval. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.3.0 (build 130), 20 Nov 2026

**New**
- **X unfollows (automatic), opt-in.** A new routine (Automations → + → X unfollows (automatic)) that unfollows accounts that don't follow you back for you, through your own signed-in Safari: up to 25 a day by default (at most 40), only inside your window (10:00-20:00 by default), at least 10 minutes apart and spread through the day. The list is made once, from your Following page or Grok Bot's file, and never grows by itself (Rebuild list makes a new one); mutuals, your keeps, accounts with 50,000+ followers and anyone whose page shows "Follows you" are never touched. Each account gets one background tab that is checked (handle and user id, signed in as you, says Following), clicked (Following → Unfollow), checked again (now says Follow) and closed; your other tabs are never touched. A login page, challenge, rate limit, "Something went wrong", the wrong account, a lost tab or 3 accounts failing in a row stop it for the day with one message; two hard stops in a row hold it until you press Resume. One summary a day. **Try 3 (no unfollow)** checks the next profiles without clicking. A list made from Safari holds what X loads at first in a background tab (about your 50 most recent follows); press Rebuild list when it's done, or use Grok Bot's file for a longer one. Off by default; owner-only (agents may only pause or resume it).
- **Settings → Jobs** shows the new routine's on/off switch, and your switch file's `x` (now also covering automatic unfollows) and new `x_unfollows` keys turn it off too.
- The manual X unfollow list is unchanged and now points to the automatic one.

**Fixes**
- Profile checks match the exact `@handle` (a page for `@name2` is never taken for `@name`).

Hmunmawi still does everything it did in 1.2.0: the daily answer, Apple apps with the Rejection Shield, live sales, websites and search with Search health, social (YouTube Shorts, Instagram Reels and carousels, Reddit, Discord and X: tracked, planned and reminded, never posted for you), job switches, publishing, crashes and self-healing, money and offer codes, alerts, AI limits and autopilot with approval. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

## 1.2.0 (build 120), 20 Nov 2026

**New**
- **Settings → Jobs: one-tap on/off switches for the jobs your scripts run.** Hmunmawi reads a small JSON switch file in your workspace (`config/hmunmawi-switches.json`, else `config/social_channels.json`, found through your workspace folder; or any file you choose) and shows each true/false as a switch with a one-line explanation: each channel (Reddit, Discord, Instagram, YouTube Shorts, X), Instagram details (post suggestions, new carousels, warm-up sessions), "account warmed up" per platform (Reddit, Discord, Instagram), and any other switch your file has (name them with `_labels` and `_help`). Flipping one changes only that value, in place: your `_comment`, unknown keys, order and spacing stay exactly as they were. The file is checked, then written atomically, and each flip is noted in the activity log. A file that isn't valid JSON, or a value that isn't true or false, is left alone and the tab says why; with no file, the tab explains how to add one. Your scripts see the change on their next run, so turning a job off never needs a code change. Pausing a whole scheduled Mac job stays on its row in Automations (… → Pause / Resume). Format and an example reader: [Job switches](docs/PRIVATE-WORKSPACE.md#job-switches).
- Agents can open the new tab with `hm set key=settings.tab value=jobs`.

Hmunmawi still does everything it did in 1.1.4: the daily answer, Apple apps with the Rejection Shield, live sales, websites and search with Search health, social (YouTube Shorts, Instagram Reels and carousels, Reddit, Discord and X: tracked, planned and reminded, never posted for you), publishing, crashes and self-healing, money and offer codes, alerts, AI limits and autopilot with approval. Full list: [docs/CAPABILITIES.md](docs/CAPABILITIES.md).

**Docs**
- Gap check of the docs against the code: the capability list now also covers the daily answer, live sales, outreach and mail, the Search health card, share cards, the portal, the Wall of Apps, and install, updates, keys and backups, and says which parts are built in and which come from your own scripts. The private workspace guide adds job lists, a table of hand-off files, the Search health report format and script contract, fifteen workflow recipes (publishing on a schedule, social planning, search health, AI jobs and more) and an optional second AI while the first is paused. New diagrams, each with a plain-text list first: how it fits together, alerts, the morning answer, a workspace feeding the app, AI jobs, social planning, publishing, search health fixes, key recovery after an update, the Wall of Apps, the release gate and live sales. The script feed guide documents card `items`, figure formats and the events that start a fix script. Docs only.
- New guide, [Your private workspace](docs/PRIVATE-WORKSPACE.md): how to build your own private repo of scripts, data and AI briefs that drives Hmunmawi, with a folder layout and `.gitignore`, a script feed example, how each capability is fed, running AI jobs on your own Mac (pause and one-at-a-time lock), a blank STATE.md, an AGENTS.md starter with the capability-sync rule, and where keys live. Linked from the README, the capability list, the guide and AGENTS.md. Docs only.
- The README's Win / Worry / Next table now highlights every capability (Apple apps, websites and search, YouTube Shorts, Instagram Reels and carousels, Reddit, Discord and X as tracked and queued work, publishing, crashes, money, alerts and autopilot with approval) and has a "What it can run for you" list below it. The add-ons and script feed guides, and the guide's Connections section, say the same, and say plainly that Hmunmawi never posts to a platform for you.
- The README's "Next" row now covers more than X: your own scripts can feed in Shorts or Reels plans, carousels, Reddit or Discord post ideas, X posts and articles as to-dos (this uses the existing script feed and Mac jobs add-ons; nothing new is built in). Added a "Post ideas and to-dos" section to the script feed guide.
- The README's Win / Worry / Next table now shows what Hmunmawi looks after for your Apple apps and for everything else you run through add-ons. The three flow diagrams in the docs have a plain-text list before them and no `<br/>` in their labels, so they read cleanly in the GitHub iOS app and other viewers.
- The docs now match 1.1.4: the YouTube Google sign-in file, key re-import and the fresh Keychain item, the signing-identity banner, the release signature gate and the CI-gated publish step, the connection check intervals, and the pull-request rules for `main` (SECURITY and RELEASING agreed). Removed a repeated section in RELEASING and closed an unclosed fold in the guide.

## 1.1.4 (build 114), 20 Nov 2026

**Fixes**
- **YouTube recovers by itself:** the YouTube connection can now use a Google sign-in file (client id, client secret and refresh token, the kind your own upload scripts already use) instead of an API key, and re-imports it from its saved file at launch with no typing. Any connection with a known key file is re-imported the same way, and a key typed in Settings is also kept in a private file (mode 0600) in `~/.config/hmunmawi/keys/` (owner extras only; a normal install keeps keys in the Keychain alone), so a later signature change can't leave a connection needing a re-entry.
- **Key check:** `Hmunmawi --verify-secrets` no longer reports the old YouTube API key as failed when the YouTube Google sign-in is in place: a connection satisfied by an alternative credential counts as ok.

**Release process**
- A release is refused unless its code-signing designated requirement is identical to the previous release's (`scripts/check-designated-requirement.sh`, run by `release.sh` and again by `publish-release.sh`), so an update can never re-ask macOS permissions or Keychain keys.

## 1.1.3 (build 113), 20 Nov 2026

**Fixes**
- **Moving between a development build, the release build or a new certificate:** keys saved by the earlier copy of the app can't be read or changed by the new one without a Keychain password box, which Hmunmawi never shows, so every connection with a key file stayed "needing attention". Hmunmawi now saves such a key in a fresh Keychain item of its own (the old one is left alone) and re-imports it from its saved file at launch, with no click and no password box. The same applies to its other saved settings (trust key, flags).
- **New signing identity noticed:** when the app is signed differently from the last launch, Settings → Permissions and the activity log say so and list exactly which macOS permissions to switch on again (Full Disk Access, Files & Folders, Calendars, Accessibility, Automation), because macOS ties those grants to the signature.

## 1.1.2 (build 112), 19 Nov 2026

**Fixes**
- **Launch never freezes on a permission prompt:** if a saved key file is in a protected folder (Documents, Desktop, Downloads, iCloud or an external drive), macOS may ask permission the first time, for example after an update. Hmunmawi now reads those files in the background after the window and menu bar are up, instead of stopping at launch until you answer. Each file is read once per launch. If macOS refuses a file or it takes long, that connection is marked as needing attention (and noted in the activity log), and connections check in as soon as their keys are in.

## 1.1.1 (build 111), 19 Nov 2026

**Fixes**
- **Mac jobs tile:** a routine that failed and then ran fine again no longer keeps the tile red. Any later successful run clears the earlier failure. The record of a successful run is internal only: it never shows in the activity log, Today, notifications or the menu bar, can't trigger a rule, and only the latest one per routine is kept.
- **Failure messages:** a failed routine now shows the line that explains the problem (an error, a timeout, a denied permission), not just the last line of its output.

## 1.1.0 (build 110), 19 Nov 2026

**Fixes**
- **AI pause:** AI-credit messages no longer pause AI routines. Only a real session or weekly limit does, and a date more than about a week away is ignored.
- **Post drafts:** the routine now checks X's published algorithm daily instead of weekly.
- **Ticker:** a sale's age keeps moving. Yesterday's sale no longer reads "1 minute ago" all day.
- **Ages everywhere stay current:** "5 minutes ago", "yesterday" and the like now update by themselves every minute in
  the menu bar panel, Today, Log, Settings, Reviews, Status and the rest of the app, using one shared formatter.
- **Menu bar panel:** App Store Connect version updates are labelled "App Store Connect" instead of "Hmunmawi", so one
  app's review status no longer looks like Hmunmawi's own.
- **UI test helper:** `scripts/uitest/ax.swift menubar` opens the panel on macOS versions where the system hosts
  menu bar icons, including when the icon is tucked behind the notch.

**Easier to reach the menu bar panel**
- **Shortcut from anywhere:** ⌃⌥H opens and closes the panel, even when macOS hides the icon behind the notch. Change
  it or turn it off in Settings → Menu bar. It needs no extra permission.
- **Panel button** in the window's toolbar, with the shortcut as its hint.
- **Slimmer icon:** a narrower "H" with its dot. New installs show the icon alone; a number you already chose stays.
- **A one-time tip** when macOS has hidden the icon: how to open the panel and how to ⌘-drag the icon into view.

**For maintainers**
- **Releases wait for CI:** `scripts/publish-release.sh <version>` pushes `main`, waits for the CI workflow on
  that commit to pass, and only then tags and publishes the GitHub release. If CI fails, nothing is published.
- **Build tooling:** CI uses `actions/checkout` and `actions/setup-node` v7, and the live-sales worker tests run on
  Vitest 5 with the latest Cloudflare test plugin.

## 1.0.0 (build 100)

The first public version. Hmunmawi is a calm Mac app for indie app developers: it reads your numbers, tells you
what matters each day, and asks before it acts. Free and open source.

**Every day**
- **Today:** one page with what went well, what to watch and what to do next, written in plain words from your own
  numbers. Money, reach and health at a glance, your projects (apps and websites) side by side.
- **Money:** earnings by month up to today (Apple's monthly reports, and the current month from Apple's daily
  sales so far), where each payment stands (paid, due, overdue), and where every rupee or dollar went.
- **Costs and profit:** your tools and plans (free ones from a startup program listed, never counted), API credits
  with their spend read from Anthropic's cost report, OpenAI, xAI, OpenRouter and DeepSeek accounts, plan limits
  with reset times, and an AI job pause for your own scripts.
- **Menu bar:** an "H" with a health dot, an optional number (sales, downloads, reviews, things waiting or things to
  fix) and a panel with today, your connections, the latest moments and anything waiting for your OK. A sale that
  arrives while the window is closed plays its moment when you come back.
- **Mac notifications** that stay quiet: grouped per app, bursts combined, quiet hours respected, never for sample
  numbers, and a problem only if it's still there 7 minutes later (the same one at most every 12 hours).

- **Publish from an agent:** `hm publish` writes your portal and runs your approved upload command (waits for your OK
  unless you allowed it). A public copy now also drops any list line that names an amount.

**Your sources**
- Connections for App Store Connect, RevenueCat, PostHog, Sentry, Google Search Console, Bing Webmaster Tools,
  YouTube, X, Cloudflare and your own scripts. Live purchase updates through a small worker in your own
  Cloudflare account. A day reported by two sources is counted once.
- Works for apps on every Apple platform: iPhone, iPad, Apple Watch, Mac, Apple TV and Vision Pro. Releases, TestFlight builds
  and Submit for Review follow each version's own platform.
- Keys stay in your Mac's Keychain. Connections run as separate, sandboxed add-ons you approve, never see your keys,
  and can be disconnected (keys deleted) from Settings → Connections.
- **Your own numbers:** a small script can add cards to any page (see docs/SCRIPT-FEED.md).

**Doing things for you**
- **Routines:** reminders, website checks, offer-code expiry warnings, post drafts from your bank, AI briefs about
  your numbers, outreach follow-ups, your own scripts (with an optional settings file) and your Mac's own scheduled
  jobs, one or several times a day or every 1–60 minutes, each with a try-out mode first. Everything that changes
  something waits for your OK.
- **X, the way the maintainer runs it:** your X numbers through your Safari login (no API, no key), your X at a
  glance (pinned post, latest article, a post that's taking off, your top replies), drafts at your best
  hours, reply ideas and a daily unfollow list from Grok Bot or, without it, found by Hmunmawi through your
  Safari login (replies drafted free by Apple's on-device AI, or your AI key), all checked; you always post, reply and unfollow by hand
  (docs/X-SETUP.md).
- **Post drafts that follow X:** weak drafts are skipped, the best goes first, and the ranking follows X's published
  algorithm (checked weekly, no AI; changes logged and undoable).
- **Publish:** your numbers as a portal web page in the app's colours, light or dark (earnings by month, apps, the App
  Store, subscribers, retention, trends, X, Google Search and Bing, YouTube, outreach, attention, startup programs, your account and more), with sections you choose, a "safe to show anyone" switch and an
  optional upload command for Cloudflare Pages or Netlify.
- **Share cards** for a week of your numbers, ready to post.
- **Agents** (Claude Code, Cursor and others) can read what the app shows and stored numbers (`hm data-read`), and
  ask for actions through `hm` or MCP, under the same approval rules.

**Wall of Apps**
- Add your app from Settings → About; every entry is checked against the App Store automatically, and the README
  shows a mosaic of app icons with a full list, both rebuilt by themselves. Once your app is on the wall you can
  share it on X, and you can browse the community's apps in the app.

**Safety**
- Self-healing: a Mac job that fails is started once more; a connection that stops answering is restarted; missed
  runs catch up; fix scripts you pick in Settings (for example, free disk space when it runs low) run by themselves
  and wait for a new OK if the file changes.
- Daily backups (a full copy, the settings when they changed, and small daily snapshots), with an encrypted copy in
  iCloud Drive if you want one; a damaged database is restored automatically.
- Signed activity log, signed approvals, and nothing personal in the app or its code.
- Signed with Developer ID and notarized by Apple; in-app updates through Sparkle 2.10.1 (signed feed).
