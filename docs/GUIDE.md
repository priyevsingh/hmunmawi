<p align="center"><img src="images/icon.png" width="96" alt="Hmunmawi icon"></p>

<h1 align="center">The Hmunmawi guide</h1>

<p align="center"><b>Everything the app does for you, page by page.</b><br>
<sub>Pictures from a real developer's Mac running three live App Store apps. Money, counts, names and anything private are blurred.</sub></p>

<p align="center"><img src="images/real-today.png" width="860" alt="Hmunmawi's Today page on a real developer's Mac"></p>

<p align="center">
☀️ <a href="#today-">Today</a> &nbsp;·&nbsp; 📱 <a href="#apps-">Apps</a> &nbsp;·&nbsp; 📬 <a href="#log-">Log</a> &nbsp;·&nbsp; ⚙️ <a href="#automations-">Automations</a> &nbsp;·&nbsp; 🎬 <a href="#studio">Studio</a> &nbsp;·&nbsp; 🔔 <a href="#menu-bar-and-notifications-">Menu bar</a><br>
🎛️ <a href="#settings-">Settings</a> &nbsp;·&nbsp; 🌐 <a href="#your-own-portal-">Your own portal</a> &nbsp;·&nbsp; 🔌 <a href="#connections-">Connections</a> &nbsp;·&nbsp; 🤖 <a href="#agents-and-the-hm-command-">Agents</a>
</p>

> [!NOTE]
> Most actions come in two flavours: **Sort it for me** (Autopilot: Hmunmawi does it, after showing you the result) or
> **Show me how** (Hands-on: the steps, and you do it). Anything that changes App Store Connect or sends a message
> always waits for your OK.

> [!TIP]
> The short list of everything Hmunmawi does is in [CAPABILITIES.md](CAPABILITIES.md). To drive it with your own scripts, drafts and AI briefs, see [Your private workspace](PRIVATE-WORKSPACE.md).

---

<br>

## Today ☀️

> [!TIP]
> **What you get:** one look each morning tells you if your apps had a good day, what to worry about and what to do next, without opening App Store Connect or five dashboards.

One sentence on how things are going, the biggest win and worry, then **Today's story** and the cards below. A **project switcher** in
the toolbar (All projects, or one project) narrows every page to that project's apps and websites. Near the top right, dedicated buttons open **Today's story**, Refresh, the **Menu bar panel**, and Settings.

#### ✨ Headline and moments
**Feel every payment as it happens.**

<details><summary>How it works</summary>

The latest payment (a sale, renewal, free trial, intro offer, refund or review) slides by at the top, and each payment also plays a short moment of its own. The menu bar’s Latest list shows the same payments. Right-click a row in Purchases, or choose Replay last purchase animation in the menu bar panel, to play that moment again (the real payment, with no new entry or notification). The panel closes first so the moment plays in the main window. Reduce Motion (System Settings) turns the animations off. A payment that arrived while the window was in the background still plays when you bring Hmunmawi forward.

</details>

#### 🆕 What's new and Start here
**Know what changed after an update, once.**

<details><summary>How it works</summary>

After an update, a card under the headline lists what is new since the version you last used (up to five versions,
newest first), each change in a line or two with a button to its screen. **Got it** puts it away for good. A fresh
install shows **Start here** instead: three short pointers to Today, Connections and Automations. The update window
shows the same notes before you install; both come from one file in the app.

</details>

![What's new card on Today](images/guide/today-whatsnew.png)

#### 📊 Money, Reach, Health
**Know in three numbers whether today is good.**

<details><summary>How it works</summary>

Each card has a big number and a small bar chart, and says which is which. **Money:** the big number is what you earned in 14 days after Apple's cut; the bars are people paying each day (4 weeks). Apple's subscription report is a day or two old: when live payments reach Hmunmawi with full details, the sentence counts the people paying now, with Apple's own count and its day beside it; otherwise it is Apple's count with its day. MRR and its 90-day range sit underneath, and the ⓘ says how many subscriptions have auto-renew on, off or unknown, and which part of the big number is a live estimate. **Reach:** the big number is how often your pages were shown on Google and Bing (impressions) plus YouTube views in 28 days, not the number of people (your real website visitors are the *Visited* step of the journey); the bars are first-time App Store downloads a day. **Health:** crash-free sessions (all your apps together each day; the scale starts just under the lowest day so small dips show), and the sentence names anything that needs a look (developer membership, unreleased apps). Point at a bar to see that day's number; click anywhere on the card to open it.

</details>

#### 📖 Today's story
**3 wins, 3 worries, and what to do next—ranked by what hurts or helps the business most.**

<details><summary>How it works</summary>

Opens from the **Today's story** toolbar icon (or scrolls into view on Today): compares wins and worries against each number's own baseline, pairs each item with its app and channel icon, and ranks live subscriber and revenue drops ahead of static star-rating notices.

</details>

#### 🗂️ Your projects
**See each app or website on its own when you have several.**

<details><summary>How it works</summary>

Each project (a group of apps, or a website) with its visitors, enquiries and search numbers. Click one to see only its numbers. Set projects up in Settings → Projects.

</details>

#### 🧭 Your journey
**See where people drop off between finding you and paying you.**

<details><summary>How it works</summary>

The last 28 days from *Seen* (Google, YouTube, Bing) → *Visited* → *Saw an app* (product page) → *Downloaded* → *Paid* → *Earned*, with the share that made it to each step.

</details>

#### 👉 Next steps
**Get a concrete thing to do today, based on your own numbers.**

<details><summary>How it works</summary>

Worked out from your own numbers, no AI: search queries with no page, pages Google shows on its first page (position 10 or better, 100+ times in 28 days) that get under half your site's own click rate (rewrite the title and description), channels pulling this week, countries that look but don't download. Mark one Done and the number it should move is compared 14 days later, even after the step stops showing. Ads are suggested only above the cost per download you set in Settings → General. Store-page, ads and price Next steps stay as suggestions: those store suggestions are not written to App Store Connect, and Hmunmawi does not buy ads or change prices. Press **Copy brief** on any step to copy a ready prompt brief for Claude Code or another coding agent.

</details>

#### 🔎 Search health
**See when Google, Bing or AI search stops seeing your website, and fix it from here.**

<details><summary>How it works</summary>

Each of your websites with its search health (all clear, worth a look, needs attention) and its top problems, from a `search_health.json` report your own monitor script writes. **Problems and fixes** lists every problem in plain words with the fixes your script offers: an API action or an AI code fix (run by your script; an AI fix should only open a pull request for your OK), or Safari steps you do yourself in one new tab that Hmunmawi opens on Bing Webmaster Tools or Search Console after you confirm, and closes when you are done. Hmunmawi itself submits nothing to search engines. A website project with no report shows **Choose file…**. Format and script: [Search health](PRIVATE-WORKSPACE.md#search-health).

</details>


![Your journey and Payday & profit](images/guide/today-money.png)

#### 💰 Payday & profit
**Know when Apple pays you, how much, and what's really left after your costs.**

<details><summary>How it works</summary>

Apple's next payment (from Apple's finance report; the date comes from Apple's payment calendar, so it's an estimate), this month's forecast, what came out of your pocket so far (prepaid API credits don't count) and what's really yours. The **Next payment** box on the Money page uses the same Apple fiscal months and the same estimate: about 33 days after Apple's month ends, the pattern every payment has followed (Apple's own limit is 45 days). *Sort it for me: Predict* asks the AI where the month will land. *Export for accountant* (the share button on the card): Apple's payouts by fiscal month, with a box for what reached your bank, saved as a CSV. Details: [AI credits, costs and profit](AI-AND-COSTS.md).

</details>

#### 🎁 Startup programs <sub>(Money page)</sub>
**See all your free credits from startup programs in one place.**

<details><summary>How it works</summary>

Credits from startup programs, approved and in review, if a script of yours sends them ([format](SCRIPT-FEED.md#startup-programs-card)). Plans and credits from a program can also be marked free, so they're listed but never counted as a cost.

</details>

#### 🧠 AI & subscriptions
**Never get surprised by an AI bill or a plan running out.**

<details><summary>How it works</summary>

Each AI plan and API credit, how much is used and when it resets, plus the App Store Connect API's hourly request budget. Spent one-time credit grants fold quietly into a single **Finished grants** line instead of staying highlighted as `"running hot"`, and plans whose reset window passed without a fresh reading show a clear **Gone quiet** warning (also exposed as `"stale": true` in `hm usage`).

</details>


![AI & subscriptions and Your week, in a story](images/guide/today-ai.png)

<sub>On the maintainer's Mac this card tracks their own Claude credits, including a monthly credit shared between a research job of their own and Hmunmawi's AI. Your card shows whatever you use: any provider, plan or credit.</sub>

#### 📖 Your week, in a story
**Share your week on X or with your team in one click.**

<details><summary>How it works</summary>

A ready-to-share summary of the week (sales, wins, worries, releases). *Polish* has the AI tidy it (and Settings → General includes an **AI weekly digest polish** toggle); *Copy* puts it on the clipboard. Share cards turn the same numbers into a picture (the paying count names the day of Apple's report it comes from), with money in your currency, in dollars, or both.

</details>


<br>

## Apps 📱

> [!TIP]
> **What you get:** everything about one app on one page: is the next version on its way, will it get rejected, are people staying and paying, and what they say about it.

One tab per app, each with a dot: red for crashes to fix, amber for another serious problem, green otherwise (hover to
see why). At the top: reviews waiting for a reply, then **Coming soon**: every app that isn't on the App
Store yet gets its own launch track, Building → TestFlight → Submitted → In review → Live, read from App Store Connect,
so you see at a glance how close each one is to launch. An app with no new build or version for 30 days shows as one
quiet "Parked" line. (On the maintainer's Mac this strip shows unreleased apps, so it's left out of the pictures.)

![Next version, Rejection Shield and the app's numbers](images/guide/apps-release.png)

#### 🚀 Next version
**Always know exactly where your release is.**

<details><summary>How it works</summary>

Where the version in progress is: Building → TestFlight → Submitted → In review → Live, with its build and the live version.

</details>

#### 🛡️ Rejection Shield
**Catch what would get you rejected before Apple does, and fix it in a click.**

<details><summary>How it works</summary>

Before you submit, what could get the version rejected (a missing build, review contact, promotional text, What's New in a language), with a **Ready to submit checklist** banner and 1-click **Fix reversible** items. *Fix it for me* fixes the small things after showing you the change; *Draft it for me* writes text; **Submit for Review** only after your OK.

</details>

#### 🧹 TestFlight tidy-up
**Keep TestFlight clean without hunting through old builds.**

<details><summary>How it works</summary>

Expire old builds, or see how.

</details>

#### 🔢 The app's numbers
**See an app's health in one row.**

<details><summary>How it works</summary>

Downloads, active subscribers (live where full payment details arrive, with Apple's last count and its day beside it), crash-free rate, download-to-paid, new subscribers, monthly recurring revenue and installs. Star ratings come from a feed, or from the public App Store page (switch in General).

</details>

#### 📝 How vX did
**Find out whether your last release helped or hurt.**

<details><summary>How it works</summary>

A week after a release goes live, a report card comparing the 7 days after with the 7 before. App Store go-live timestamps are aligned to your local calendar day so the summary and Release timeline always match.

</details>


![Release timeline, Stability, Reviews and Offer codes](images/guide/apps-quality.png)

#### 🕒 Release timeline
**See which version changed what.**

<details><summary>How it works</summary>

Every version, when it started and went live, and what changed in the week after.

</details>

#### 📬 Customer release notifications
**Email customers who asked for updates when a new version goes live.**

<details><summary>How it works</summary>

Keep per-app customer subscriber lists (imported from CSV with or without headers, `First Name`/`Last Name` columns, or pasted names and emails with or without `< >`) locally on your Mac. When a new App Store version goes live (patch releases off by default), Hmunmawi automatically prepares a plain-text release update email draft—checked with anti-spam rules and your **Words I never use**—and waits for your explicit approval in **Log → Needs your OK** (`release.notify`). You can draft for **one subscriber** (with an explicit confirmation if they already received that version), a **selected subset**, or the **full list**, and customize any individual recipient's subject or body inside **Edit → Recipients** before sending. Approved emails go out individually through your configured TLS/STARTTLS SMTP or Zoho Mail (Safari), and incoming unsubscribe replies and bounces mark subscribers inactive automatically with **1-click Undo**. **Remove** asks first, can be undone, and leaves a do-not-mail record (the address and dates only), so a later import can't add that person again; **Forget** takes them off it. Removing someone from one app leaves their other apps alone.

</details>

#### 🩺 Stability
**Spot a crash or freeze problem before the reviews do.**

<details><summary>How it works</summary>

Crash-free sessions (production builds, a weighted rate over the last 7 complete days; red only when an app is below 98% on at least 40 sessions with at least 2 people crashing; TestFlight sessions are opt-in, and a version that was not on the App Store yet that day is left out), and freezes from Sentry cleanly split into freezes on older releases versus the live version (and whether your own code was on the screen thread). Strictly read-only inside Hmunmawi; when an open non-hang Sentry issue or live-version code freeze needs investigation, a **Copy brief for Claude** button copies the formatted triage brief and links for your session.

</details>

#### ⭐ Reviews
**Answer reviews in seconds, in your own words.**

<details><summary>How it works</summary>

The newest reviews. Open un-replied reviews are proactively drafted into **Log → Waiting** (`review.reply`), or press *Draft reply* here to edit in place; sending always asks first.

</details>

#### 🎟️ Offer codes
**Hand out promo codes without a spreadsheet, and never run out by surprise.**

<details><summary>How it works</summary>

Import the offer-code CSVs App Store Connect exports (Import CSV, or *Find CSV files* in your Downloads), or *Import from a web page* for a tracker behind a login (read once through Safari, where you're already signed in). **Copy next code** copies an unused redeem link, notes who or where it went, and marks it shared, with Undo. Custom codes show their share count. The Expiry watchdog and the offer-code routine warn before codes run out or expire; a rule can text you when 20 or fewer are left.

</details>

![Offer codes: import, copy the next code, custom codes and subscription offers (codes and counts blurred)](images/guide/offer-codes.png)


![Featuring nominations, Product page tests and From website to money](images/guide/apps-growth.png)

#### 🏆 Featuring nominations
**Pitch Apple for a feature without starting from a blank page.**

<details><summary>How it works</summary>

Your App Store featuring nominations and their state. *Draft one* writes the pitch with AI; every send waits for your OK.

</details>

#### 🧪 Product page tests
**Know which store page works better.**

<details><summary>How it works</summary>

Running A/B tests and custom product pages.

</details>

#### 🔗 From website to money
**See whether your website actually brings downloads and money.**

<details><summary>How it works</summary>

The last 7 days from your website's product page → App Store taps → downloads from websites → downloads → earned.

</details>


![Still opening, Why people stop paying](images/guide/apps-paying.png)

#### 🙏 Ask for a review after a good moment
**Get more good ratings by asking at the right time.**

<details><summary>How it works</summary>

A reminder card when the numbers are going well.

</details>

#### 📈 Trends
**See the direction, not just today's number.**

<details><summary>How it works</summary>

Active subscribers, first downloads and rating over time.

</details>

#### 🔁 Still opening
**Know whether people keep using your app after day one.**

<details><summary>How it works</summary>

Day 1, 7 and 28 retention from Apple's own sample of people who share analytics.

</details>

#### 💔 Why people stop paying
**Understand why subscribers leave, so you can keep more of them.**

<details><summary>How it works</summary>

Trials, subscriptions that ended (and how many in their first week), failed payments (and how many Apple recovered), refunds, and how many are still paying by plan after 1, 3, 6 and 12 weeks.

</details>


![How people find the app, Rivals & prices](images/guide/apps-discovery.png)

#### 🔍 How people find the app
**Learn which countries and channels bring your downloads.**

<details><summary>How it works</summary>

Seen on the App Store → opened the page → downloaded, top countries, in-app events, and where first downloads came from (search, browse, app referrer, web referrer).

</details>

#### 🔭 Rivals & prices
**Keep an eye on competitors without checking their pages.**

<details><summary>How it works</summary>

Add a rival app; its rating, price and version are checked daily from Apple's public App Store data.

</details>


<br>

## Log 📬

> [!TIP]
> **What you get:** nothing slips through: every reply, follow-up and request waiting for you is in one place, and you can see exactly what happened and when.

Everything that came in, and what's waiting on you.

![Outreach, Mail replies, Planned steps, Out in the world](images/guide/log.png)

#### ✅ Needs your OK
**Approve or skip anything waiting, in one place.**

<details><summary>How it works</summary>

Every action waiting for approval (yours, a routine's or an agent's), with Approve or Skip. Multi-field `set-key` requests group into one card (showing non-secret fields inline while masking secrets, and superseded requests prune automatically when you save a connection manually), outreach and review drafts are editable before you approve, and **Approve all non-critical** lets you clear routine approvals in one tap while leaving critical owner-only items (`submit`, `vercel.redeploy`, `python-repair`, `outreach.send`, `release.notify`, `review.reply`, `set-key`, `remove-*`, `publish`) for individual review.

</details>

#### 📣 Outreach follow-ups
**Never forget to follow up with a journalist or creator.**

<details><summary>How it works</summary>

People you pitched (press, creators, partners) whose follow-up is due. *Open outreach* shows the full list: who, for which app, when you wrote, notes, a do-not-contact mark, **Auto-updated** bookkeeping badges with **1-click Undo**, and replies matched from your mail. A routine watches for replies (respecting do-not-contact, embargo, 1-follow-up-per-outlet, and repitch-only-on-major/minor-release rules), pre-drafts your next outreach email into Log → Waiting (`outreach.send`), and checks coverage (new posts on their site's feed). Outbound sending runs only after your Approve click over **TLS/STARTTLS SMTP** (port 465 or 587) or **Zoho Mail compose in Safari**. In the outreach editor, paste the outlet's page and press **Check** before adding: Hmunmawi reads that one page and says whether it loads, whether there's an email or contact form, whether it reads paid-only ("sponsored post", "review fee"), its language, and whether the outlet is already on your list (same name, website or address; a shared mail provider like gmail.com never counts). Agents get the same with `hm outreach-check`.

</details>

#### ✉️ Mail replies
**See who answered your pitches without digging through your inbox.**

<details><summary>How it works</summary>

Replies to your outreach, from Apple Mail, TLS IMAP, or Zoho Mail via Safari (Settings → Connections → Outreach replies). Only sender, subject and date are read across the inbox; message text (`BODY.PEEK[TEXT]` or Zoho `md.do`) is read **only** for threads matching your outreach list (leaving unread state untouched) to pre-draft your next email locally.

</details>

#### 🗒️ Planned steps
**Try a change and find out if it worked.**

<details><summary>How it works</summary>

Changes you're trying (a price, a paywall line) with the date to check the result. The *judge my changes* routine compares before and after.

</details>

#### 🌍 Out in the world
**Know when Apple is down, what Apple announced, and who's talking about you.**

<details><summary>How it works</summary>

Apple's system status, Apple developer news, and mentions of your apps on Hacker News, Bluesky and your GitHub repo.

</details>

#### 🧾 Every step, newest first
**See exactly what happened and who did it.**

<details><summary>How it works</summary>

The signed activity log of everything Hmunmawi, its routines and agents did.

</details>


<br>

## Automations ⚙️

> [!TIP]
> **What you get:** the chores run themselves, and you can see at a glance that they all ran today, or which one needs you.

![Who runs what, and Your Mac's day](images/guide/auto-day.png)

#### 🗺️ Who runs what
**See every automation on one map, and which one failed.**

<details><summary>How it works</summary>

Every routine, Mac job and bot on one map: where its data comes from, who works on it (your Mac, your bot, the cloud, you) and where the result lands. A dot shows what happened today. Click one to open it: Run now, Pause, Show log. Each of these asks first unless you allowed it. Jobs Hmunmawi can't see by itself (a script's own scheduler, a cloud job) can join the map through a small job list file ([format](PRIVATE-WORKSPACE.md#job-list-format)).

</details>

#### 🕰️ Your Mac's day
**See at a glance that today's jobs ran.**

<details><summary>How it works</summary>

A 24-hour strip of every run today, and what runs next. A job you **paused** stays on the strip as a **Paused** row with its **Resume** button, so it is never lost. If a job leaves a Safari tab behind that Hmunmawi cannot tell from one of yours, a **Leftover Safari tabs** card appears between This week and the Expiry watchdog with a **Close them** button; tabs it can recognise are closed on their own, and none of yours is ever closed by guessing.

</details>


![This week, Expiry watchdog, Always on](images/guide/auto-week.png)

#### 📅 This week
**Plan the week's recurring work once and forget it.**

<details><summary>How it works</summary>

The weekly routines, day by day. **+** adds a routine. Kinds include reminders, website watch, offer-code expiry, AI briefs on your numbers, post drafts from your bank, outreach follow-ups and replies, keys that stop working, judging your changes, your own scripts and your Mac's jobs. A routine can also put its message in a calendar named "Hmunmawi", so it reaches your iPhone and Watch. Post drafts skip weak drafts and follow X's published algorithm by themselves ([how](ROUTINES.md#post-drafts-that-follow-xs-algorithm)). Full list: [Routines](ROUTINES.md).

</details>

#### 𝕏 Your X, on autopilot (you still post)
**Show up in the right conversations every day, with or without Grok Bot.**

<details><summary>How it works</summary>

*X reply ideas* and *X unfollow list* ask **who reads X**: Grok Bot (it reads and searches X for free), or Hmunmawi itself through your signed-in Safari, read-only. Without Grok Bot or an AI key, replies are drafted **free by Apple's on-device AI**: nothing leaves your Mac. You always post and reply yourself; unfollows are by hand from the list, or, if you add **X unfollows (automatic)**, a few a day done for you in your Safari. It is off by default, asks every time you switch it on (who to unfollow, how many a day, who to keep), checks every account on its own profile first, stops at any sign of trouble, and has a list screen (**Settings → Jobs → View list**) that shows what it did, who is next and when it is **Complete**. Set it up: [Set up X](X-SETUP.md); how it works: [X unfollows, explained](X-UNFOLLOWS.md). Hmunmawi opens X as little as it can: it skips its own X read when another reader already refreshed your numbers in the last 6 hours, and a failed read waits before trying again.

<table><tr>
<td width="50%" align="center"><b>🤖 With Grok Bot</b><br><img src="images/guide/x-reply-ideas-grok.png" alt="X reply ideas with Grok Bot"></td>
<td width="50%" align="center"><b>🧭 Without Grok Bot</b><br><img src="images/guide/x-reply-ideas-ondevice.png" alt="X reply ideas via Safari with Apple's on-device AI"></td>
</tr></table>

Your X at a glance, on the X card (Today → Reach → X):

<p align="center"><img src="images/guide/x-glance.png" width="480" alt="X card glance, numbers blurred"></p>

When and how Apple's on-device AI is used: [Apple's on-device AI](AI-AND-COSTS.md#apples-on-device-ai).

</details>

#### ⏳ Expiry watchdog
**Never get caught by an expired certificate or domain.**

<details><summary>How it works</summary>

Certificates, provisioning profiles, keys with an end date and domains, with days left. Under the slider button, **Plans and trials**: type a service, the day its trial ends or its plan renews, and an optional note (for example "set pay-as-you-go to $0"); it's reminded like a certificate, by your expiry rules. Vendors rarely share these dates through an API, so you type them once (agents: `hm plan-add`). The slider button also holds your **Apple Developer membership renewal date** (Apple's API doesn't share it; your developer account shows "Renews …" under Membership): press **Add the renewal date**, pick the date and press **Save the date** (**Remove the date** clears it). Once saved, the Health page, the menu bar and your expiry alerts follow it, and it wins over a date a bot or feed provides. After you renew, set the new date there.

</details>

#### 💚 Always on
**Know that the things that must keep running, are.**

<details><summary>How it works</summary>

Helpers that should never stop (a relay, a local server), with safety nets and what happens if one fails.

</details>


<br>

## Studio

> [!TIP]
> **What you get:** a short vertical video about your app, with a presenter you choose, in three steps. Beta, off until you switch it on in **Settings → Studio**. It then shows as the fifth page (⌘5).

**Before the first one:** a picture of your presenter (only one you have the rights to use), the video website you use or your own key, and, if you like, your YouTube channel.

### Before you switch it on

Read these first. The app shows the same warnings where they apply.

| What to know | In plain words |
|---|---|
| **Google Flow, Automatic** (the default for Flow) | Studio opens Flow in Safari and clicks for you. Google's terms don't clearly say whether a program may do this. **Google could restrict your account.** Prefer not to? Choose **By hand**, or use your own key |
| **Your money** | On a website, Studio uses the credits in your own account and never buys any. With your own Gemini or fal key, the provider charges you, after your click on a price or inside *Make Shorts by itself*, up to your monthly limit |
| **Your presenter** | Use only a picture you have the rights to use |
| **AI label** | Videos with a presenter are always marked as made with AI on YouTube |
| **Health topics** | Studio warns when a script sounds like health advice: YouTube doesn't pay for AI presenters who act as health experts. Say what your app shows instead |
| **Other services** | Google, YouTube, fal and any website you pick have their own terms. Following them is up to you |

> **AI agents:** tell the owner the first two rows before you help set up Studio.

### From idea to scheduled Short

```mermaid
flowchart TD
    I["Idea: app and topic"] --> W["Words: you read them first"]
    W --> P["Picture of your presenter"]
    P --> C["Four clips"]
    C --> F["Studio finishes it on your Mac"]
    O["Or your own video"] --> F
    F --> V["You watch it"]
    V --> Y{"Your choice"}
    Y -->|"Yes, schedule it"| T["On YouTube: private until its time"]
    Y -->|"Only save it"| S["Saved on your Mac"]
    T --> R["Views and percent watched"]
```

| How the picture and clips are made | Who presses create | What it uses |
|---|---|---|
| Google Flow, **Automatic** (the default for Flow) | Studio, after your click | Your Flow credits |
| A website **by hand** | You | Your account there |
| **With my key** (Gemini or fal) | Studio, after your click on a price (or *Make Shorts by itself*) | Your key, inside your monthly limit |

### Three steps on the page

1. **Idea.** Pick the app, the topic, and the place and outfit. Your saved AI key writes the words (inside its monthly budget), else Apple's AI on this Mac; or press **Write the words myself**. You read the words first, pick one of three first lines and change what you like; only then **Make this Short** goes on. Ideas also come from new versions of your own apps.
2. **Make.** With **Google Flow** Studio does this step itself: press **Make it on Google Flow**, look at the picture, then **Yes, make the video** (see *When Studio works in Google Flow* below). With another website, or with **Google Flow: By hand**, press **Open website**: the text is copied and your browser opens the site. Add the picture shown on the page, paste, and press create there. New files in Downloads are picked up while a Short waits for them, or drop them on the page. First the picture, then four clips. You look at both before they are used. If one message doesn't give you separate clips, **Copy one text per clip** always works. Then Hmunmawi checks the words, adds captions, your app screen and the end card (when it has your app's icon), and sets the sound level, all on this Mac.
   **With your own key** there is nothing to copy: **Make the picture**, look at it, then **Yes, make the video**. Each button shows the most it can cost, with the words beside it, and the rest runs by itself. If an agent changed something since you last looked, the button waits until you looked again. When you make one clip again, the old one stays until the new one is here (**Keep the old one**).
3. **Watch.** See it to the end, change the title, text, time, app screen or one clip, then **Yes, schedule it** or **Only save it**.

### When Studio works in Google Flow

```mermaid
flowchart TD
    A["You press start"] --> B["Checks the account and reads your credits"]
    B --> C["Adds picture and words, presses create once"]
    C --> D["Flow works: you can use your Mac"]
    D --> E["Downloads the result into the Short"]
    B & C & D & E -.->|"Flow gets in the way"| M["Tries once more by itself"]
    M -->|"works"| G["Goes on where it was"]
    M -->|"still stuck"| N["Note on your screen"]
    N -->|"Continue"| G
    N -->|"Stop, or 30 minutes"| X["Run ends: start again from the page"]
```

| The note on your screen | What it does |
|---|---|
| **Continue** | Goes on where it was. Nothing is started twice |
| **Open Flow** | Opens your project in Safari, to sign in or to answer what Flow asks |
| **Stop** | Ends the run. What was already sent is looked for the next time, not sent again |

The note is a small window in the top right corner that never takes the keyboard. The same buttons are on the Studio page, and a notification tells you when you are not looking at that Short. Some things end the run at once, without a note: too few credits, a Short you changed meanwhile, or Studio being unable to keep its record of what it started.

<details><summary>What it does, and what it never does</summary>

- **On by default for Flow** (**Settings → Studio → Google Flow: Automatic**); choose **By hand** to do everything yourself. The first time it says what it does and what could go wrong, checks the two permissions (Accessibility and Safari), and you choose the signed-in account and your Flow project. Google's terms don't clearly say whether a program may do this, and Google could restrict the account. Flow has to be shown in English.
- **Safari:** Studio works in its own tab, in short visits, and closes it each time. While it needs the mouse, Safari comes to the front and its window fills the screen, then goes back to its size (a full-screen window is used as it is). Keep the Mac unlocked and leave the mouse alone then: if you use it, Studio waits. A banner over a button is waited for, too. While Flow is working you can use your Mac.
- **Credits:** before each start it checks the account and reads your credits; not readable or not enough means it stops. It never buys anything, and a sign-in, a robot check, terms or an offer are left to you. Flow's own question about credits is answered only when it names no more than the expected number.
- **Never twice:** each start is written down before the button is pressed and never pressed a second time by itself. If Flow shows nothing of it, press **Look for it**, or look on Flow yourself and choose **Don't wait for it**.
- **Downloads:** only new pictures or clips in exactly the expected number, in 1080p or 720p (**Download quality**). The clips are put in order by the words said in them; if that isn't clear, you look first. From Downloads Studio takes only files that macOS says came from Flow. If you changed the words, the look or the picture meanwhile, the result isn't used.
- **Show me the picture first** (on): the clips, which use most credits, wait for your yes.
- **Try it for free:** `hm studio-flow-check` tests the connection without using credits: account, credits, buttons and, if you ask, a download or a picture upload (taken out again). It starts nothing. Your agent can run it once you chose the account on the Studio page.

</details>

### You decide, your agent helps

```mermaid
sequenceDiagram
    participant A as Your agent
    participant S as Studio
    actor Y as You
    A->>S: studio-new, studio-clips-add, studio-check
    S-->>A: what is next, and whose turn it is
    A->>S: studio-publish
    S-->>Y: a card that opens the Studio page
    Y->>S: watch it, then Yes, schedule it
    S->>S: upload as private with its public time
```

| Step | Your agent (`hm studio-*`) | Only you |
|---|---|---|
| Ideas, words, first lines, place and outfit | Yes | |
| Hand in and check pictures and clips; app screen; your own video | Yes | |
| Edit title, text or time before the upload; finish, save, stop | Yes | |
| See status, results, costs; check the Flow connection | Yes | |
| Start a step paid with your key | Can only ask | Your click on the price |
| Schedule on YouTube | Can only ask | **Yes, schedule it** |
| Start a picture or clips on Flow; **Continue** on the note | No | Yes |
| Change or unschedule on YouTube; remove from the list | No | Yes |
| Settings, monthly limit, YouTube sign-in | No | Yes |

The one thing that goes on without your click is the app's own Short from **Make Shorts by itself** (off by default), which stops at **Watch**. All commands: [HM-COMMANDS.md](HM-COMMANDS.md).

### Everything else

<details><summary>Making the words, picture and clips</summary>

- **What it costs on a website:** Hmunmawi pays for nothing. The website uses your own account and credits there; the page shows an estimate for Google Flow from a dated price list, and your credits left as you typed them, or as Studio read them on Flow.
- **With your own key:** in **Settings → Studio** choose **With my key**, pick Google Gemini or fal, paste a key (checked for free, kept only in the Keychain) and confirm your monthly limit. A Short costs up to $2.48 with Gemini and $2.76 with fal by the prices of 1 January 2027. The highest price is counted before each call; the service's own report can raise that number, never lower it. It is given back only when nothing was bought for sure. A call cut off without an answer may have been paid: it stays counted and you are asked before another try. Set a limit at the service too: a spend cap for your Gemini project (Google calls it experimental, and it can take about 10 minutes), or a small prepaid balance at fal with automatic top-up off. Hmunmawi never adds credit or a payment method.
- **Make Shorts by itself:** off until you switch it on, and only with posting days set. When a posting time in the next 7 days has no Short, the app picks an idea, writes the words, and makes the picture and the clips inside your limit, one Short a day at most and one at a time. It stops at **Watch** and waits for you. Only the first try of each picture and clip needs no click; after a failure, a Stop or a quit in between, every further paid step of that Short does. A script with a warning waits for you.
- **If the spending record is damaged,** or your Mac or its disk changed, nothing is paid until you confirm your limit and what this month has cost. Setting the clock back never starts a new month.
- **A new scene each time:** choose a mood for each app in **Settings → Studio** (Training, Calm and recovery, Style and confidence, Everyday). Studio then fills in a place, an outfit and a pose, and uses every place of the mood once before one comes back. **Shuffle** gives another, and what you type is kept. An app without a mood follows your usual wish.
- **Kinds of Short:** *One clear point*, *Problem, then fix* and, when your App Store page says what is new, *What's new*. Studio suggests the one you used longest ago.
- **Your own prompt** (website way): **Use my own prompt** sends your text to the video website exactly as written (at most 8,000 characters). Give the words said in each clip too, for the captions and the word check.
- **Several accounts at a video website:** keep a name, the credits left and the reset date for each in **Settings → Studio**, and switch on the page. You still sign in on the website yourself.
- **Hints before anything is made:** a long line, a start almost like an earlier Short, or a number or big claim that isn't on your App Store page. They stop nothing.

</details>

<details><summary>Your app in the video, and your own videos</summary>

- **Your app in motion:** under **Change something → App screen** choose a screen recording (MP4 or MOV, at most 3 minutes) or a screenshot. The recording fills the picture from a spoken word on, or at once, for one or more clips, and starts at the second you choose. Its own sound is left out. It stays on your Mac inside the Short's folder; look that nothing private is in it.
- **App demo:** a kind of Short where the presenter opens and closes and your recording fills the two clips between. Choose the recording beside the words.
- **Use my own video:** a video you filmed or recorded (MP4 or MOV, at most 2 minutes 57 seconds, so that the end card still fits) becomes a Short: captions of what you say, even sound, the end card, and your schedule. All of it stays in; a wide one is cut to fill the upright picture. You say whether it shows realistic people or scenes made or changed with AI, and YouTube gets exactly that answer; **Change something** corrects it before your Yes. Words heard wrong are corrected under **Change something → Captions**.

</details>

<details><summary>YouTube: approving, connecting, changing</summary>

- **Your Yes:** it counts for exactly the video, title, description, time, channel and cover on screen, once. Anything changed since then means you look again. No `hm` command, card or notification can give it. The video is uploaded as private with its public time, marked as AI-made, with your made-for-kids answer (your own video carries the AI mark only if you said so). After that you change it in YouTube Studio, or here once you allow it (see *Change what is scheduled*).
- **Connect YouTube:** **Settings → Studio → Connect** (or the button on the first-time page) takes you through it once. 1. Make a free Google project in Personal mode with the Google Account of your channel, and in it a client of the type "Desktop app". 2. Turn on **YouTube Data API v3** and **YouTube Analytics API** in the API library. 3. Paste the client ID and secret (or choose the file), press **Sign in with Google**, and allow everything in your browser. Personal mode works only for the account that made it, needs no review by Google, and its sign-in doesn't end after 7 days. In an older project with the status "Testing" it does, until you press "Publish app" there; Google then shows a page saying the app isn't verified, which you can pass because it is your own.
- **A sign-in saved for the YouTube connection** goes on working for Studio as before, with the rights `youtube.upload` and `youtube.readonly`. Nobody has to connect again. Without any sign-in, videos are saved on this Mac.
- **Change what is scheduled:** press **Let Studio change it** once. Google then asks you again with one extra right, `youtube.force-ssl` (edit your videos); the sign-in you have stays in use unless the new one is for the same channel and can do everything the old one could. Then **Change time or text** and **Take off the schedule** are buttons on a scheduled Short. Studio reads the video back after every change and says so when YouTube didn't take it. A Short taken off stays on YouTube, private, and can be scheduled again. Videos that are public, or about to be, are left alone. No `hm` command can do this.
- **Your whole channel:** other Shorts on your channel (newest 200 uploads, asked at most once an hour) show under **Coming up** and **How they did** and open on YouTube. Private and unlisted videos aren't shown. YouTube has no mark for Shorts, so Studio goes by its rule: upright or square and at most 3 minutes (1 minute before 15 October 2024).
- **Days without a Short:** when a day of your plan in the next week has nothing scheduled, the page says so, and a notification comes once on the day before.
- **Posting days and made for kids:** set both in **Settings → Studio**. The public time has to be at least 15 minutes away.
- **Related video:** YouTube lets no app set it, so a scheduled or public Short reminds you, with the button to YouTube Studio, until you press **Done with it**.
- **The link on your channel:** **Settings → Studio** has an App Store link per app to copy, once you typed your provider token there. Apple counts its installs under "youtube" in App Analytics, from five first-time downloads on. They are never split by Short, because Apple doesn't tell. A connection that sends `store.campaigns` snapshots shows the number on the page.
- **What works:** from 20 public Shorts with at least 20 views each, Studio compares one thing at a time (kind, app, first line, weekday) by percent watched and says what clearly stands out, with the numbers. It is a hint and changes nothing.

</details>

<details><summary>After publishing: lists and results</summary>

- **Finished Shorts:** open any scheduled, public or saved Short to play it there. Lists longer than eight have **Show all**, the Short on screen is marked in them, and **Back** (⌘[) returns to the one before. Agents can ask YouTube whether an uploaded one is still scheduled with `hm studio-verify` (read only).
- **Remove from list:** on a stopped or saved Short, or one whose folder is not found. Only the list changes: the video files stay, and "Find folder" in Studio settings brings it back. Anything else is stopped first; a scheduled Short stays listed until it is public or taken off the schedule.
- **How they did:** views, and the average percent watched (above 100% is possible, because Shorts play again by themselves). Open a public Short to see where viewers stopped, if YouTube gives it: a Short with few views may never get it. Both come from YouTube's reports, run two to three days behind, and need the right `yt-analytics.readonly`; without it you see views only.
- **Disconnect:** **Forget it on this Mac only**, or **End it at Google too**, which also ends every other sign-in of the same Google project.

</details>

<details><summary>Safety, stops and files</summary>

- **Checks:** every file from a website is opened first by a small helper without network or keys, and refused if it isn't a normal picture or video. The word check uses macOS's on-device speech recognition; a language this Mac doesn't have shows "not checked", never a tick. Scripts that sound like health advice show a warning.
- **When something stops:** the page says why in one sentence, with one button to go on. After a restart a Short carries on from its last finished step; a cut-off upload asks you first and never uploads twice. Quitting during an upload or a paid call asks first, and an app update waits for it.
- **Where things are:** one folder per Short in `~/Movies/Hmunmawi Studio` (you can change it). Videos are never in Hmunmawi's backups. 30 days after a Short is done, its raw clips are offered for the Trash.
- **Speed:** finishing runs in a helper at low priority and waits while the Mac is hot or in Low Power Mode, unless you press **Finish now**. With Studio off, nothing of it runs; only results you already paid for are still fetched, once.
- **Not in the Beta:** other video services than these two with a key, and working by itself on other websites than Google Flow.

</details>

<br>

## Menu bar and notifications 🔔

> [!TIP]
> **What you get:** you hear about a sale, a bad review or a broken build the moment it matters, and nothing else.

- An **H** in the menu bar with a health dot (green, amber, red, grey), an optional number (sales, downloads,
  reviews, things waiting for you, or things to fix), and a panel with today's headline, connections, the latest
  moments (every payment, including free trials and intro offers), a Replay last purchase animation button
  that closes the panel first so the moment plays in front, approvals and quick numbers.

#### 🔔 Notifications
**Hear about what matters, and only that.**

<details><summary>How it works</summary>

For new purchases and renewals, refunds, 1- and 2-star reviews, other reviews, build and review changes from Apple, a connection that stops working, and a rating that drops (by the amount you choose). Grouped per app, held during quiet hours, at most 6 an hour; a problem only if it's still there 7 minutes later. The whole path as a picture: [How an alert reaches you](CAPABILITIES.md#how-an-alert-reaches-you).

</details>

#### 🤫 Pause notifications
**Get quiet when you need to focus.**

<details><summary>How it works</summary>

For 1 hour, until tomorrow, or until you switch them on. *Send a test notification* checks the setup.

</details>


![Menu bar settings: notifications](images/guide/set-menubar-01.png)

<br>

## Settings 🎛️

> [!TIP]
> **What you get:** it works your way: your currency, your quiet hours, your AI (or none), your backups.

Settings (⌘,) lists its panes in a sidebar on the left, grouped like System Settings: General and Menu bar; Connections, Projects, Jobs and Studio; Rules and Permissions; Publish and Backups; About. Every pane is always in view, at any window size.

#### 🧩 General
**Make it behave exactly the way you like.**

<details><summary>How it works</summary>

**Your extras** (at the top): what your own setup switches on. A **workspace folder** (your private repo: Find my key looks in it, Settings → Jobs finds its switch file there), a **key folder** and a **repositories folder** Find my key looks in first (nothing is read until you press Find my key), the **AI job pause card** for your own AI runner (Today and the menu bar), the **Zoho Mail reader** (adds Zoho Mail to Connections → Mail, read through your Safari login), **X numbers from a file** and a **fixed time zone** that every date and "today" follows. Each row says where it comes from: Settings, your workspace's `config/hmunmawi-extras.json` ([recipe](PRIVATE-WORKSPACE.md#your-extras-from-your-workspace)) or, on a Mac that has one, the owner settings file, which wins and can't be changed here. A choice made here wins over the workspace file. The **Keychain-prompt watcher** row is read only: it comes only in builds you make yourself. Agents read the list with `hm extras` and change it with `hm set key=extras.<name>`.

**Keep this Mac awake for routines** (Off, While plugged in, Always; off by default): stops idle sleep while Hmunmawi runs, so routines and Mac jobs run on time; the screen still sleeps and closing a laptop's lid still sleeps the Mac. **Words I never use**: one word or phrase per line, then `|` and why (optional); `re:` starts a pattern. Post drafts and reply ideas that use one are skipped, the drafting AI is told to avoid them, and scripts and agents check any text with `hm lint-text`. Rating-drop alerts, star ratings from the public App Store page, a warning at 80% of a service's request limit, quiet hours, the weekly digest, the add-on sandbox, and fix scripts that run by themselves when a problem appears (they wait for a new OK if the file changes).

</details>

**Live sales** (near the bottom of General) sets up a small worker in your own Cloudflare account. Fill in your app
names (`bundle.id=Name`) first: the worker only takes your own apps' notifications. When a new Hmunmawi version
brings worker changes, it updates the worker by itself with the token you saved (address and keys stay the same);
**Update worker**, next to Remove, does it on demand; if Cloudflare refused the saved token, Live sales says so and a field for a new one shows there. [How it works](ASC-WEBHOOK-RELAY.md#keeping-the-worker-up-to-date)

**The App Store webhook secret is permanent.** Hmunmawi creates it once, the first time you set up the webhook worker, keeps it in your Mac's Keychain, and reuses the same secret every time the worker is updated or set up again (**Update worker**, a new version bringing worker changes, or a fresh setup). It is never rotated automatically or on a schedule. If the Keychain can't be read at that moment, Hmunmawi stops and changes nothing rather than making a new secret. If you ever reset it yourself (delete the Keychain item, then press **Update worker**), Hmunmawi makes a new one and updates Apple's webhooks for you: it sets the new secret on each one, pings it and checks the delivery.

![General: Your extras](images/guide/set-general-00.png)

![General: alerts, quiet hours, digest, sandbox, fix scripts](images/guide/set-general-01.png)

<details><summary>More in General: appearance, currency, export, AI</summary>

Appearance, the currency money is shown in, the ad cost per download, **Export your data** (reviews, daily numbers or every event, as CSV or JSON, as far back as you choose), and **AI wording**: pick a provider (Claude, OpenAI, Gemini, OpenRouter, Groq, Mistral, Ollama or any OpenAI-compatible service), a model and your key (with **Find my key** discovery and built-in per-model pricing for Claude, OpenAI, Gemini and Groq, plus optional toggles for unpriced models and AI weekly digest polish). Everything works without AI. What AI writes, the monthly limit and Apple's free on-device model: [Use any AI model, or none](AI-AND-COSTS.md#use-any-ai-model-or-none).

</details>

![General: export and AI](images/guide/set-general-02.png)

#### 🔑 Connections
**Plug in every source once, safely.**

<details><summary>How it works</summary>

One section per source, keys saved in the Keychain, *Find my key* (including Vercel, GitHub tokens from `gh` CLI, and AI provider keys), **Detect from repo…** on Vercel (for single or comma-separated multi-project setups), Check Now and Disconnect. A key that was found from a file is re-imported from that file at launch, in the background after the window is up, so a protected folder never freezes the start; if macOS refuses the file, only that connection is marked as needing attention. A key saved by a differently signed copy of the app is re-saved in a fresh Keychain item, with no password box. Also **how fast sales arrive**: next morning (Apple's daily report), within minutes (Apple's notification history, with an In-App Purchase key) or within seconds (a free worker in your own Cloudflare account, see [the relay guide](ASC-WEBHOOK-RELAY.md)), and **Outreach replies & sending** (Apple Mail, Zoho Mail via Safari, or IMAP/TLS SMTP with presets for Gmail, iCloud, Outlook and Fastmail).

</details>

![Connections](images/guide/set-connections-00.png)

#### 🗂️ Projects
**Look at each product on its own.**

<details><summary>How it works</summary>

Group apps into a project or add a website (visitors, enquiries, search); the toolbar switcher uses these.

</details>

#### 🎚️ Jobs
**Turn a job or a channel on or off with one tap, no code.**

<details><summary>How it works</summary>

The on/off switches your own scripts read, from a small JSON file in your workspace: each channel (Reddit, Discord, Instagram, YouTube Shorts, X), Instagram details (post suggestions, new carousels, warm-up sessions), "account warmed up" per platform (on = no warm-up steps, only real post ideas), and any other true/false your file has. Each switch has a one-line explanation. Hmunmawi changes only the value you flip, writes the file atomically and keeps every other key and note as it was; your scripts see the change on their next run. Every flip is written to the activity log. No file yet? The tab says how to add one, or press **Choose…**. To stop a whole scheduled Mac job instead, use **Pause** on its row in Automations. File format: [Job switches](PRIVATE-WORKSPACE.md#job-switches).

At the top, **Run by Hmunmawi** lists the jobs Hmunmawi itself runs for you: X unfollows (automatic), Watch my services, Mac-alive heartbeat (Sentry), Check links on my site and Check my workspace Python. Each shows "Not set up" with a **Set up…** button (the same form as Automations → +) until you add it, then an on/off switch with when it runs and its last result. **X unfollows (automatic)** shows its status (Not started, Running, Paused, Held or Complete) under its switch, with a **View list** button beneath it; switching it on always opens the **Start** sheet first, and a plan that is **Held** waits for you to press **Resume** in the list screen ([how it works](X-UNFOLLOWS.md)). Nothing there deploys, repairs or posts without your OK.

</details>

![Jobs: Run by Hmunmawi with Set up…, and channel switches](images/guide/set-jobs-00.png)

#### 🎬 Studio
**Switch Studio on and choose how it works.**

<details><summary>How it works</summary>

The switch (off by default), your presenter picture, how videos are made (a website or your own key), the monthly limit, Google Flow, YouTube, posting days and the folder for videos. Agents can't change any of it. See [Studio](#studio).

</details>

#### ⚡ Rules
**It reacts to events the way you would.**

<details><summary>How it works</summary>

"when this happens, do that", in plain sentences, each Hands-on, Try out or Autopilot (with **Switch to Autopilot** nudges on eligible rules). Ready-made rules by group: money moments (new subscriber, refund, billing problem), trends, reputation (low reviews), stability, AI & subscriptions, offer codes, releases (TestFlight feedback, an expiring certificate, a failed Xcode Cloud build), the weekly story, Mac jobs and your website going down.

</details>

![Rules: ready-made rules](images/guide/set-rules-01.png)

#### 🔐 Permissions
**Grant everything once, never mid-task.**

<details><summary>How it works</summary>

Every Mac permission Hmunmawi can use, why, and whether it's allowed, with *Check again*. Asked once at setup, never in the middle of a run. If the app is signed differently from the last launch (a development build, the release build or a new certificate), a banner here, and the activity log, name exactly which permissions to switch on again (Full Disk Access, Files & Folders, Calendars, Accessibility, Automation), because macOS ties each grant to the signature. *Got it* dismisses the banner.

</details>

![Permissions](images/guide/set-permissions-00.png)

#### 🌐 Publish
**Your numbers on the web, your way.**

<details><summary>How it works</summary>

See [Your own portal](#your-own-portal-) below.

</details>

#### 🛟 Backups
**Never lose your history.**

<details><summary>How it works</summary>

Daily copies on your Mac with Restore, *Back up now*, an encrypted iCloud Drive copy with its **recovery code** (save it in your password manager; without it the copy can't be opened on another Mac), *Bring back*, and *Fetch everything again* (re-reads up to 70 days from your sources; duplicates are skipped). Your release subscribers, outreach marks, wording rules and deal listings are part of the copy; bringing back an older one keeps everyone who unsubscribed or was marked "Don't contact again", and waiting mail asks you to check your Sent folder first. *Last copy* shows when iCloud Drive last got one; after 3 days without one Hmunmawi says so on Today and in the log. If the app's signature changed and the key is locked, **Unlock old key** asks macOS once; if that isn't possible, **Start with a new key** keeps the earlier copies in a folder of their own.

</details>

![Backups](images/guide/set-backups-01.png)

#### 💜 About
**Who made it, and the Wall of Apps.**

<details><summary>How it works</summary>

Version, the story, a **Sponsor on GitHub** link, and the [Wall of Apps](WALL-OF-APPS.md).

</details>

<br>

## Your own portal 🌐

Hmunmawi lives on your Mac, but you don't. The portal is how your numbers come with you: Hmunmawi publishes
them as **one self-contained web page** that opens in any browser, so you can check how your apps are doing from
your iPhone on the train, your iPad on the sofa, or a friend's laptop, without the app.

**Why you'd use it**

- **Your numbers anywhere:** Host it once (Cloudflare Pages or Netlify are free) and bookmark it, or add it to your
  iPhone's Home Screen. It looks right on a phone and follows light or dark mode.
- **Share without sharing your Mac:** Give your co-founder, team or investors one link instead of App Store Connect
  access or screenshots. Put it behind a login (for example Cloudflare Access) so only they can open it.
- **Build in public:** Switch on *Safe to show anyone* and the same page becomes a public "open startup" page with
  downloads, ratings and growth, but no money.
- **Always current, no server of ours:** With *Publish again after each refresh*, the page on your Mac is rewritten
  every time Hmunmawi checks your sources, and your own upload command puts it online (at most every 2 hours when it
  runs by itself, or right away with *Publish now*). Your Mac does the work; nothing goes through us.

Good to know: the page is only as fresh as your Mac's last publish. If your Mac is asleep or off, the page shows the
last numbers it published, with the time at the top.

![A published portal (numbers blurred)](images/guide/portal.png)

It follows the viewer's light or dark setting (shown here in dark), in the same colours as the app: money in greens, reach in blues,
health in purples, people in oranges.

**One tap on the menu opens every section,** so on a phone you jump straight to what you want:

<p align="center"><img src="images/guide/portal-menu.png" width="820" alt="The published portal's menu, open, listing every section"></p>

| | | |
|---|---|---|
| ![Earnings, lifetime access, store](images/guide/portal-more-a.png) | ![Trends, X, YouTube](images/guide/portal-more-b.png) | ![Outreach, attention, startup programs, account](images/guide/portal-more-c.png) |
| Earnings by month, lifetime access, the App Store | Rating trends, X, YouTube | Outreach, attention, startup programs, developer account |

**Your X, the same way as in the app:** followers and their trend, the week's numbers, your X at a glance (pinned
post, latest article, taking off, top replies) and the last 24 hours of posts and replies, in the same colours and
type as the hub portal's X card. A public copy leaves out the post feed and the names of people you replied to.

<p align="center"><img src="images/guide/portal-x.png" width="760" alt="The published portal's X section, with example numbers"></p>
<p align="center"><sub>Example numbers.</sub></p>

**On a phone, like your hub portal:** the menu bar stays on top, and round **↓ / ↑** buttons at the bottom right
jump to the end or back to the top (each shows only when it would move you).

<table><tr>
<td width="50%" align="center"><img src="images/guide/portal-phone-top.png" width="300" alt="Published portal on a phone: menu bar and the jump-to-bottom button"></td>
<td width="50%" align="center"><img src="images/guide/portal-phone-x.png" width="300" alt="Published portal on a phone: X section and the back-to-top button"></td>
</tr></table>

#### 📄 What's on it
**One page with everything that matters, readable on any screen.**

<details><summary>How it works</summary>

At a glance (the week's biggest moves), today, money, every app's downloads, health, this week, from website to money, users, retention, website traffic and languages, **Google Search and Bing (times seen, clicks, position; the queries people typed stay out of a public copy), earnings by month since launch, lifetime access per app, the App Store (conversion, countries, install sources), subscribers and plans, rating trends, X, YouTube, outreach follow-ups, what needs attention, startup programs, your developer account** and the latest events. Each section appears only when its data exists. You tick each section in Settings → Publish; new sections from a new connection are added until you switch them off.

</details>

#### 🙈 Safe to show anyone
**Share your progress publicly without revealing your income.**

<details><summary>How it works</summary>

Leaves out every money amount, the sales list and the problem list, for a public page.

</details>

#### 📁 Where it goes
**Keep a fresh copy every day, with a week of history.**

<details><summary>How it works</summary>

A folder on your Mac (you choose it). *Publish now*, or *Publish again after each refresh* to keep it current. A dated copy is kept for the last 8 days, linked at the bottom as "Earlier copies". Sample numbers are never published.

</details>

#### ☁️ Hosting is yours
**Put it online where you like, in one step you approve.**

<details><summary>How it works</summary>

Add an upload command and Hmunmawi runs it in the portal folder after each publish. The Examples menu fills one in for **Cloudflare Pages** (`npx wrangler pages deploy`) or **Netlify** (`npx netlify deploy`); any copy command of your own works too (the folder's path is in `$HM_PORTAL_DIR`). The command runs only after you approve its exact text, gets none of Hmunmawi's keys (your tool uses its own login), stops after 2 minutes and runs at most every 2 hours on its own. Protect a hosted page with a login unless it's safe to show anyone.

</details>


![Settings → Publish](images/guide/set-publish-00.png)

### What a full portal can look like: the maintainer's setup

On the maintainer's Mac the same sources also feed a larger private portal, built with their own scripts on top of
Hmunmawi's data (it isn't part of the app; it shows how far the idea goes). Numbers and private names are blurred.

**The menu opens every section in one tap:** Today, Lifetime free, Apps, Subscribers, Users, X, YouTube, Outreach,
Earnings, This week, Money, Store, Retention, Trends, Website & search, Social warm-up (optional, for new accounts only; hidden once an account is warmed up), Attention, Startup programs,
Account and the Automation map.

<p align="center"><img src="images/guide/hub/menu.png" width="820" alt="The portal's menu, open, with every section"></p>

| | |
|---|---|
| ![Lifetime earnings, today, yesterday at a glance](images/guide/hub/p-00.png) | ![Apps](images/guide/hub/p-06.png) |
| Lifetime earnings, today (live) and yesterday at a glance | Each app's week |
| ![App Store funnel and install sources](images/guide/hub/p-08.png) | ![Startup programs](images/guide/hub/p-27.png) |
| App Store product page, install sources, countries | Startup programs and free credits |
| ![Six-week trends](images/guide/hub/p-14.png) | ![X](images/guide/hub/p-15.png) |
| Six-week trends: rating, users, crash-free, rivals | X: impressions, engagement, followers, last 24 hours |
| ![Website health](images/guide/hub/p-17.png) | ![AI assistants reading the site](images/guide/hub/p-18.png) |
| Website speed, devices and countries (Cloudflare) | AI assistants reading the site |
| ![Languages](images/guide/hub/p-20.png) | ![Monthly earnings](images/guide/hub/p-26.png) |
| Website languages and what's next | Monthly earnings since launch |

#### 𝕏 X, on the maintainer's own portal

How the X features in this guide look on the maintainer's device every day: the week's impressions, engagement and
followers against last week, the **Last 24 hours** feed of every post and reply (Grok Bot's free reads and the Safari
read), and **X at a glance**: pinned article, a post taking off, top replies. Hmunmawi's published portal mirrors this
card ([above](#your-own-portal-)). Numbers and post texts are blurred.

<p align="center"><img src="images/guide/hub/p-15.png" width="820" alt="The maintainer's hub portal X card: week's numbers, last 24 hours, pinned and top replies (blurred)"></p>

#### 📲 What reaches the maintainer's phone

**Every important moment arrives as an iMessage, without opening anything.**

On the maintainer's Mac, their own scripts send short iMessages through the Mac: a purchase or renewal the moment
Apple reports it, AI usage warnings (80% of a session, 90% of the week) and when AI jobs pause and resume, and a
daily digest of the numbers. These come from the maintainer's scripts, not from Hmunmawi itself. They show what you
can wire up with your own scripts next to the app.

| Purchases and AI limits | The daily digest |
|---|---|
| ![Purchase and renewal alerts, AI usage warnings, AI jobs paused and resumed (amounts blurred)](images/guide/hub/imessage-alerts.png) | ![The daily digest: downloads, search, AI assistants and languages over 7 days (numbers blurred)](images/guide/hub/imessage-digest.png) |

One of those scripts also sends a **Messages sent to you** card to Hmunmawi through the [script feed](SCRIPT-FEED.md),
so the Log page shows how many messages arrived each day, how many waited for quiet hours, and what kind they were:

![Messages sent to you, a card added by the maintainer's own script](images/guide/hub/messages-card.png)

<details><summary>What Hmunmawi itself can send</summary>

Out of the box, Hmunmawi alerts you through **Mac notifications**, **iMessage** (to your own number, when a rule
says so), **ntfy** (push notifications to any phone, Android included, through the free ntfy app) and a
**Hmunmawi calendar** that reaches your iPhone and Watch. Telegram, WhatsApp or Slack aren't built in; a connection
that can `notify` can add any of them ([Writing a connection](ADD-ONS.md)).

ntfy.sh allows 250 free messages a day per internet address, shared by everyone behind that address. When they are used
up, Hmunmawi keeps your ntfy alerts and sends them right after the limit resets; **Settings → Connections** turns the
ntfy row amber and says how many wait and until when.

</details>

<br>

## Connections 🔌

> [!TIP]
> **What you get:** every number you care about, from App Store Connect to your website and X, in one app, with your keys never leaving your Keychain.

| Connection | What it brings | You need |
|---|---|---|
| App Store Connect | Sales, payouts, subscriptions, reviews, ratings, versions, TestFlight, Xcode Cloud builds, offer codes, nominations, product page tests, certificates and profiles | An API key (Admin role) and your vendor number |
| RevenueCat | Active subscriptions, trials, MRR and 28-day revenue | A read-only key |
| PostHog | People using your app each day | Project ID and a personal key |
| Sentry | Crash-free sessions and freezes; with the `event:read` scope, your open problems (crashes and Sentry Uptime; Sentry Crons only if you switch them on) for Watch my services | Organization, auth token |
| Google Search Console | Google searches, clicks and pages | A service-account key |
| Bing Webmaster Tools | Bing searches, clicks and pages | An API key |
| YouTube | Views, subscribers and newest videos | An API key, or the Google sign-in file your own upload scripts already use (client id, client secret and refresh token) |
| X | Your X numbers, read through your Safari login or from a file Grok Bot writes. X's rules forbid the Safari read and X may suspend your account for it: at your own risk. Full setup with drafts, reply ideas and unfollows (by hand or automatic): [Set up X](X-SETUP.md) | Nothing |
| X (official API) | Followers, and views, likes and replies of your last 7 days' posts, once a day. X charges you for it (about $2 to $15 a month) | Your handle and a Bearer Token from console.x.com |
| Cloudflare | Website visitors and AI-bot reads | An API token |
| Vercel | Website visitors and page views (Web Analytics, per project), which commit production runs (supporting comma-separated project IDs with **Detect from repo…**), and whether your branch has a newer one that never got a deploy; Redeploy only after your OK | Project name or ID (or comma-separated list), an access token; optional Team ID, GitHub repository and a read-only GitHub token for a private repo |
| Mac jobs | Your Mac's scheduled jobs: runs, failures, Run now and Pause | Nothing |
| Script feed | Any numbers your own scripts print: [Your own numbers](SCRIPT-FEED.md) | Nothing |
| iMessage, ntfy | Alerts to your phone | Your number, or an ntfy topic |

Beyond these, the **Script feed** and **Mac jobs** connections are how everything else you run reaches Hmunmawi: a YouTube Shorts plan, Instagram Reels and carousels, Reddit and Discord post ideas, X posts, articles or a research job each appear as a card or a job on the Automations map, with a to-do when something needs you. Hmunmawi tracks, queues and reminds; anything that posts or changes something waits for your OK. See [Your own numbers](SCRIPT-FEED.md#post-ideas-and-to-dos).

Each runs as a separate sandboxed add-on that never sees your keys. Write your own: [Writing a connection](ADD-ONS.md). They check in on their own clock: Mac jobs every 5 minutes, the script feed every 10, X every 30 (its official API reads once a day), App Store Connect every hour, Vercel every 15 minutes (visitors every 3 hours), Sentry every 30 minutes, Cloudflare, PostHog and RevenueCat every 3 hours, Search Console, Bing and YouTube every 6 hours, and ntfy every 6 hours (only to see it answers).

<br>

## Agents and the `hm` command 🤖

> [!TIP]
> **What you get:** your AI coding agent can check your numbers and do the busywork for you, but nothing changes without your OK.

Claude Code, Cursor and other agents use Hmunmawi through the `hm` command or its MCP server, under the same
approval rules as you. Settings → Rules → Agents offers **Smart Autopilot (recommended)** (HMAC-signed) and lets you choose what an agent may do without asking and give it a badge. Once any badge exists, an agent without one shows as unverified and always waits for your OK.
Every command: [hm commands](HM-COMMANDS.md). Notes for coding agents: [AGENTS.md](../AGENTS.md).

```mermaid
flowchart TD
    A["An agent asks for a change"] --> B{"Badges exist and it sent none?"}
    B -->|yes| W["Waits in Log, Waiting"]
    B -->|no| C{"Always waits? (submit, send/reply, key, remove, publish, redeploy, repair)"}
    C -->|yes| W
    C -->|no| D{"Its rule says ask?"}
    D -->|yes| W
    D -->|no| E{"Allowed, Smart Autopilot, or Full Autopilot on?"}
    E -->|yes| R["Runs and is logged"]
    E -->|no| W
```

![Rules: agents](images/guide/set-rules-00.png)
