# What Hmunmawi can do

This is the single canonical list of capabilities. The README, the guide, the add-on guide, release notes and the
GitHub description all point here. When a capability is added, changed or removed in the code, change it here first
and keep everything else in step (see [the docs rule](agents/RULES.md#docs-rule-keep-the-capability-list-in-sync)).

Hmunmawi tracks, plans, queues and reminds. It uploads a video to YouTube only after you approve that video (Studio, off by default), and never posts to Instagram, Reddit, Discord or X for you, and
anything that changes something waits for your OK. Every row can be fed by your own scripts, kept in a private
repo of yours: see [Your private workspace](PRIVATE-WORKSPACE.md).

**Two words used below.** *Built in* means the app does it by itself once you connect a source. *From your
scripts* means the app shows and tracks it, but a script or AI job of your own produces it (see
[Your private workspace](PRIVATE-WORKSPACE.md#workflows-you-can-build)).

| Area | What it does | More |
|---|---|---|
| **Your daily answer** | Built in: one sentence each morning (Win, Worry, Next) from your own numbers, **Today's story** (3 wins, 3 worries, and next steps ranked so live subscriber and MRR drops outrank stale star-rating notices), the Today page (3-layer Bento hero cards for Money, Reach and Health with InfoTip conversion notes, a moment for each payment, and Replay last purchase animation in the menu bar panel or on a purchase row), a visual **Your week, in a story** KPI Bento summary with icon-badged highlights, one-click **Copy** and optional **AI weekly digest polish**, **Next steps → Copy brief** to hand any recommended step to an agent, smart refresh (`⌘R`) and concurrent **Check all** (`⇧⌘R`) with live determinate progress in both the main window and menu bar, and the menu bar "H" with a health dot, one number, and direct deep-linking to the clicked app | [Guide](GUIDE.md#today-) |
| **Apple apps** | Built in: each app organized into segmented Bento views (**Overview**, **Stability & Reviews**, **Growth & Releases**) with health dots, version pills, and `⌘[` / `⌘]` app cycling; sales, subscriptions, reviews, ratings, releases and TestFlight; a Rejection Shield that catches what could get a version rejected, shows a proactive **Ready to submit checklist** with 1-click **Fix reversible** items, offers fixes (attach a build, What's New, reviewer notes and contact) and **Submit for review**, each only after you confirm; TestFlight tidy-up; offer codes; featuring nominations; product page tests; review replies proactively drafted for open un-replied reviews into Log → Waiting (`review.reply`, posted only when you approve or press Post); **Customer Release Notifications** (`release-subscribers`): per-app customer release subscriber lists (CSV/manual import), automatic release update email drafts when a new App Store version goes live (patch releases off by default), plain-text anti-spam & **Words I never use** linting, owner-only approval in `Log → Needs your OK` (`release.notify`) before sending individually via TLS/STARTTLS SMTP or Zoho Mail (Safari), and automatic unsubscribe/bounce detection with **1-click Undo**; Day 1, 7 and 28 retention from an App Sessions file you add | [Guide](GUIDE.md#apps-), [Add-ons](ADD-ONS.md) |
| **Live sales** | Built in: sales the next morning (Apple's daily report), within minutes (Apple's notification history) or within seconds (a free relay the app sets up in your own Cloudflare account, taking only your own apps' notifications and kept up to date by the app: it updates the worker when a new version brings worker changes, or on **Update worker**). Paid sales, renewals, free trials, intro offers, refunds and the other payment events appear in the purchases list, the ticker and the menu bar’s Latest list, and each plays a short moment; a missed moment still plays when you bring the window back; replaying from the menu bar panel closes the panel first | [Guide](GUIDE.md#-general), [Relay](ASC-WEBHOOK-RELAY.md) |
| **Websites and search** | Built in: visitors and AI-bot reads from Cloudflare, plus Workers requests today against the free 100,000 a day; Google Search Console and Bing clicks, top searches and pages; a "website down" watch; next steps such as searches that have no page yet and pages Google shows on its first page that get under half your site's own click rate (rewrite the title; clicks are compared 14 days after you mark it Done); Vercel multi-project visitors and page views (comma-separated project IDs with **Detect from repo…** auto-fill), per-project deploy state and project-matched **Redeploy** waiting in Log → Waiting for your OK; Cloudflare Workers deploy status (name your Worker and, optionally, the GitHub repository: a warning when your branch has a commit Cloudflare never deployed; read only, nothing to redeploy); failing GitHub checks on the website's repository (production branch and open pull requests), told once per commit and once when they stop failing; **Check links on my site**, a weekly check of every outside link on your pages (dead only after two runs in a row; App Store links checked with Apple's lookup). From your scripts: a **Search health** card (Google, Bing and AI-search problems per site) with Fix buttons that run your own monitor script. Hmunmawi itself submits nothing to search engines | [Add-ons](ADD-ONS.md), [Search health](PRIVATE-WORKSPACE.md#search-health) |
| **Social** | Built in: YouTube subscribers, views and newest videos; X numbers (from a file, through your Safari login, which X's rules forbid, or from X's official paid API), post drafts at your best hours, reply ideas (both kept to your topics, with an "never about" list and your **Words I never use**, and refused when they name an app version that isn't the current one), and unfollows: a daily list by hand or **automatic unfollows** (opt-in, a few a day through your own Safari login, frozen list, safety stops). From your scripts: Shorts plans, Instagram Reels and carousel to-dos, Reddit and Discord post ideas. Built in: one-tap **job switches** (Settings → Jobs) that turn each channel (Reddit, Discord, Instagram, YouTube Shorts, X), automatic X unfollows and each account's warm-up suggestions on or off in your workspace's switch file, which your scripts read | [Script feed](SCRIPT-FEED.md#post-ideas-and-to-dos), [Set up X](X-SETUP.md), [Job switches](PRIVATE-WORKSPACE.md#job-switches) **X unfollows (opt-in):** you choose who (people who don't follow you back, or a number at random), how many a day and who it never touches (a Keep list, your newest follows, big accounts, mutuals); it asks every time you switch it on, checks every account on its own profile, and a list screen shows what it did, who is next and when it is **Complete** ([how it works](X-UNFOLLOWS.md)). Agents: `hm unfollow-status`, `hm unfollow-list`. |
| **Studio (Beta, off by default)** | Built in: makes short vertical videos about your apps with an AI presenter whose picture you choose. Topic and words (your AI key, Apple's AI on this Mac, your agent or you), then a picture and four clips made on a video website with your own account there (on Google Flow the app does it itself in Safari after your click, by default, or you do it by hand; if Flow gets in the way it tries once more and then asks you with a note on screen; on other sites it copies the text and picks up the files, and you can use your own video prompt) or made with your own Google Gemini or fal key (price before every step, a monthly limit, and if you switch it on one Short a day by itself up to Watch), then word check, captions, your app screen, end card and sound level on this Mac. It is saved, or scheduled on your YouTube channel only after you click **Yes, schedule it** for exactly that video; a guided sign-in connects the channel with your own Google project. Your own filmed video can be used instead of a presenter. With an extra Google right you allow yourself, a scheduled Short can get another time or text, or be taken off the schedule. The page also shows the other Shorts on your channel and posting days without one. For public Shorts: views, percent watched, where viewers stopped (when YouTube gives it) and, from 20 Shorts on, what stands out. Agents can prepare and finish a Short (`hm studio-*`); paying, uploading, Google Flow and settings stay yours | [Guide](GUIDE.md#studio) |
| **Publishing** | From your scripts: articles and posts you produce show up as to-dos and as jobs on the Automations map: what is due, what ran, what failed. Nothing goes out until you say so | [Routines](ROUTINES.md), [Publishing](PRIVATE-WORKSPACE.md#articles-on-a-schedule) |
| **Outreach and mail** | Built in: an outreach list with follow-up reminders; **check before adding** (is the page there, an email or contact form, paid-only wording, the page's language, already on your list by name, website or address); a likely duplicate is noted, never refused; **Smart Outreach**: replies matched from Apple Mail, TLS IMAP or Zoho Safari, automatic bookkeeping (replies, bounces, declines, opt-outs) with **1-click Undo**, repitch gating on major/minor updates (blocked for patch fixes) with do-not-contact, embargo and 1-follow-up-per-outlet guards, **read-only matched thread body reading** (unread untouched) that automatically pre-drafts outreach messages into Log → Waiting (`outreach.send`), and editable **approve-to-send** over TLS/STARTTLS SMTP or Zoho Mail compose | [Routines](ROUTINES.md) |
| **Crashes and health** | Built in: crash-free sessions and freezes from Sentry separated cleanly into live-release vs older-release freezes; Sentry's open problems in plain words (a new crash, a website Sentry Uptime saw down, a job Sentry Crons saw late), told once and again when closed, strictly **read-only** in Hmunmawi and ranked crash-first in `hm services` with a 1-click **Copy brief for Claude** button in `Apps → Stability`; a **Mac-alive heartbeat** to a Sentry Crons monitor, so Sentry tells you when this Mac or Hmunmawi stops; **Check my workspace Python**, which finds the venvs your scripts and Mac jobs use, tells you when an upgrade broke one and repairs it on your tap (only real venvs, with a `pyvenv.cfg`); key watch also tells you when a connection hasn't worked for a day; **Find my key** one-click key discovery and automatic Keychain recovery across rebuilds for connections, Vercel/GitHub tokens (`gh` CLI keychain) and AI providers; failed Mac jobs retried; user LaunchAgents whose program is missing are booted out and their leftover plists removed on launch; a script's **needs a look** (`job.attention`) shown amber and cleared when the script reports ok; stuck connections restarted; keys, certificates, profiles and domains watched for expiry; your own fix scripts run when disk space runs low, a website goes down, a Mac job fails or crashes jump | [Add-ons](ADD-ONS.md), [README: Self-healing](../README.md#everything-else) |
| **Money and offer codes** | Built in: payday date, monthly forecast, profit after your costs, AI credits (with spent non-monthly grants retired into a quiet **Finished grants** summary instead of alerting at 100%), **built-in AI pricing** (Claude, OpenAI, Gemini, Groq plus an optional unpriced-model toggle) and plan limits, an export for your accountant; offer codes handed out one by one and watched for expiry; **Deal & Directory Launches** (`Apps → Offer codes → Deal directories`: platform-filtered free directory catalog, pure-Swift pre-flight URL/icon/schema checks, 1-click self-serve field copy, gated `deal.pr` / `deal.email` approval in Log → Needs your OK, zero-lag `ETag` PR watcher, and a **Live Listed Links** copy panel); **Plans and trials** you type in (a trial that ends, a plan that renews) reminded like a certificate. From your scripts: the Startup programs card | [AI and costs](AI-AND-COSTS.md) |
| **Alerts** | Built in: Mac notifications, iMessage, ntfy push and an iPhone and Watch calendar, with quiet hours; ntfy alerts wait out its daily limit; told once, only if it is still true 7 minutes later | [Guide](GUIDE.md#menu-bar-and-notifications-) |
| **AI limits** | Built in: plan limits and API quotas (including live App Store Connect API, GitHub, and Cloudflare Workers) shown on aligned meters (with stale reset warnings in UI and `"stale": true` in `hm usage`), 1-click hide and restore for expired or unused local usage sources, an alert at 80%, built-in per-model pricing, a monthly AI budget and a cap per AI routine; the **AI job pause** card shows exact reset countdowns, provider lane status chips (blocked vs ready API credits), and stops your own AI scripts when you need them to wait | [AI and costs](AI-AND-COSTS.md), [AI jobs](PRIVATE-WORKSPACE.md#running-ai-jobs-on-your-own-mac) |
| **Autopilot with approval** | Built in: segmented **Automations** (**Pulse & Schedule**, **Flow Map**, **Routines**) with live running-routine progress indicators; routines on a schedule, your own scripts and Mac jobs (Run now with live elapsed progress, Pause and Resume on each job's row), on/off switches for the jobs your scripts run and for the jobs Hmunmawi runs for you (Settings → Jobs → Run by Hmunmawi), an optional **Keep this Mac awake** setting (off, while plugged in via event-driven IOKit power notifications, always) so routines run on time while preserving App Nap when Mac routines are off, rules with **1-click Autopilot nudges**, and agents such as Claude Code through `hm` and MCP; **Smart Autopilot (recommended)** (HMAC-signed) lets badged agents handle safe reads and reversible chores while critical actions (`shield-fix item=submit`, `deploy-redeploy`, `python-repair`, `outreach-send`, `release-notify-draft`, `deals-prepare-pr`, `review-reply`, `set-key`, `remove-connection`, `routine-remove`, `change-remove`, `plan-remove`, `publish`, `studio-generate`, `studio-publish`) remain strictly owner-only `alwaysAsk`; **Log** is organized into **Needs OK**, **Outreach**, and **Activity & World** with grouped multi-field `set-key` requests, inline editable outreach and review drafts, **Approve all non-critical** with determinate batch progress (never approving `alwaysAsk` items), and synchronized Menu Bar approval state | [Routines](ROUTINES.md), [hm commands](HM-COMMANDS.md), [For AI agents](../AGENTS.md) |
| **Share and show** | Built in: share cards sized for posts and stories; your numbers as one web page (the portal) you host yourself, with a "safe to show anyone" copy; the Wall of Apps | [Portal](GUIDE.md#your-own-portal-), [Wall of Apps](WALL-OF-APPS.md) |
| **Your extras** | Built in: Settings → General → Your extras, for everyone: a workspace folder (Find my key and the job switch file look there), key and repositories folders for Find my key, the AI job pause card for your own AI runner, the Zoho Mail reader through your Safari login, X numbers from a file and a fixed time zone for every date; set in the app, by agents (`hm extras`, `hm set extras.*`) or from your workspace's `config/hmunmawi-extras.json`. Each row shows where it comes from. The Keychain-prompt watcher stays in builds you make yourself | [Guide](GUIDE.md#-general), [Workspace recipe](PRIVATE-WORKSPACE.md#your-extras-from-your-workspace) |
| **Install, updates, keys and backups** | Built in: a native Swift 6 / SwiftUI notarized app engineered for macOS energy efficiency (zero idle GPU shaders, occlusion-paused clocks, inactive-tab timer gating, and full App Nap when idle) that updates itself after asking, with what changed in the update window, a one-time **What's new** card on Today after the update (**Start here** on a fresh install) that stays dismissed once you click **Got it**, and a recallable **Release Notes** viewer in **Settings → About** and the **Hmunmawi** menu; keys only in your Keychain, and a key that came from a file (an App Store Connect `.p8`, a Google sign-in file) re-imported by itself after an update; daily backups, with an optional encrypted iCloud copy | [README: Your keys](../README.md#everything-else), [Releasing](RELEASING.md) |

## Built-in connections

App Store Connect, RevenueCat, PostHog, Sentry, Cloudflare, Vercel, Google Search Console, Bing Webmaster Tools, YouTube, X,
Script feed, Mac jobs, iMessage and ntfy. One folder each in `AddOns/`; see [ADD-ONS.md](ADD-ONS.md).

## How it fits together

In plain words:

1. Your **sources** (App Store Connect, Sentry, Vercel, search, YouTube, X and the rest) are read by small add-ons
   that never see your keys.
2. Your **private workspace** (optional) adds what no add-on knows: your own scripts, Mac jobs and AI jobs, and its
   extras file switches on **Your extras** (folders for Find my key, the AI pause card, the Zoho reader, a time zone).
3. **Hmunmawi** on your Mac turns all of it into the daily answer, cards, to-dos and the Automations map.
4. Routines Hmunmawi runs itself (Watch my services, the heartbeat, link and Python checks) read what the add-ons
   found and tell you in plain words.
5. Anything that would **change** something (a redeploy, a repair, a Shield fix) waits for **your OK**.
6. **Alerts** reach your phone and Watch, and the **portal** shows your numbers in any browser.

```mermaid
flowchart LR
    S["Your sources"] --> A["Add-ons"]
    W["Your private workspace"] --> H["Hmunmawi on your Mac"]
    W --> X["Your extras"]
    X --> H
    A --> H
    H --> R["Routines that watch for you"]
    R --> P
    H --> D["Daily answer and cards"]
    H --> Q["Waits for your OK"]
    H --> P["Phone and Watch alerts"]
    H --> O["Portal web page"]
```

## How Watch my services works

In plain words:

1. The Sentry add-on reads your open problems every 30 minutes; the Vercel and Cloudflare add-ons read your production
   deploy, and with a GitHub repository set your repository's failing checks, every 15 minutes.
2. The **Watch my services** routine compares them with what it saw last time (the first read only remembers).
3. Each new problem, and each closed one, becomes one plain sentence sent to you. A failing check is told once per
   commit, and once when it stops failing.
4. A deploy that failed, got stuck or never started for your branch's newest commit also puts a **Redeploy** in
   Log → Waiting.
5. Only when you approve it does Hmunmawi ask Vercel to deploy, and only the commit you approved.

```mermaid
flowchart LR
    SE["Sentry add-on"] --> EV["Stored events"]
    VE["Vercel add-on"] --> EV
    EV --> SW["Watch my services"]
    SW --> MSG["One plain message"]
    SW --> WT["Redeploy in Log, Waiting"]
    WT --> OK{"Your OK?"}
    OK -->|yes| VC["Vercel deploys that commit"]
    OK -->|no| NO["Nothing happens"]
```

## How an alert reaches you

In plain words:

1. Something happens: a sale, a 1-star review, a failed job, a site that stopped answering.
2. A problem must still be true **7 minutes later**, so a blip never wakes you.
3. The same problem is told at most once every 12 hours, and at most 6 notifications go out an hour.
4. In quiet hours it waits, unless it is urgent (a website down still goes out) or an App Store stage change (in review, approved, sent back, live), which goes out at once.
5. It goes where you chose: a Mac notification, iMessage, ntfy, or the Hmunmawi calendar on your iPhone and Watch.

```mermaid
flowchart TD
    E["Something happens"] --> T{"Still true 7 minutes later?"}
    T -->|no| X["Nothing sent"]
    T -->|yes| R{"Told in the last 12 hours?"}
    R -->|yes| X
    R -->|no| Q{"Quiet hours and not urgent?"}
    Q -->|yes| L["Held until quiet hours end"]
    Q -->|no| C["Mac, iMessage, ntfy or calendar"]
    L --> C
```

## How the morning answer is made

In plain words:

1. Every connection checks in on its own clock (App Store Connect every hour, search every 6 hours, and so on).
2. Your scripts add their cards through the script feed every 10 minutes.
3. Each morning Hmunmawi writes one sentence from those numbers: what you won, what to watch, what to do next. No
   AI is needed; with an AI key, the morning story can add one line.
4. It shows on the Today page and in the menu bar, and a routine can send it to your phone.

```mermaid
flowchart LR
    C["Connections"] --> N["Your numbers"]
    F["Your script cards"] --> N
    N --> M["Win, Worry, Next"]
    M --> T["Today page and menu bar"]
    M --> R["Morning message, if you want one"]
```
