<p align="center">
  <img src="images/design/quickstart-steps.svg" alt="Three steps, about four minutes: install, connect App Store Connect, start" width="100%">
</p>

# 1 iOS App in 5 Minutes

Tracking one app on the App Store? This is the whole job: **install, paste one key, press Start.** Everything else is optional and stays out of your way until you want it.

> [!NOTE]
> **You do not need** a private workspace, Cloudflare, Vercel, Google Search Console, Bing, X, Grok Bot, Zoho Mail or Python scripts. They live under **More connections** for the day you want them.

## Before you start

| | You need | Why |
|---|---|---|
| 🖥️ | A Mac on **macOS 26 (Tahoe) or later** | Hmunmawi is a native Swift 6 app |
| 🔑 | An **App Store Connect** account that can make a **Team key** (Admin role) | This one key is how Hmunmawi reads your sales, reviews, ratings and builds. Read-only use, stored in your Keychain |
| 📱 | One app on the App Store (free or paid) | Free apps work too: leave the Vendor Number blank |

Want **Claude Code, Cursor or Codex** to do this with you? Give it [AGENT-SETUP.md](AGENT-SETUP.md) and skip the rest of this page.

---

## Step 1 · Install <sub>about 1 minute</sub>

1. Download `Hmunmawi-x.y.z.zip` from [GitHub Releases](https://github.com/priyevsingh/hmunmawi/releases/latest). It is signed with a Developer ID and notarized by Apple.
2. Unzip, drag **Hmunmawi.app** into `/Applications`, open it.

![Hmunmawi Setup Step 1 - Welcome](images/setup/setup-step1-welcome.png)

## Step 2 · Connect App Store Connect <sub>about 2 minutes</sub>

In the 3-step Setup wizard, press **Continue**, then **Allow App Store Connect**.

<table>
<tr>
<td width="50%" valign="top">

**I already have a key**

Press **Find my key** (it looks in Downloads and your Keychain), or paste your **Issuer ID** and **Key ID** and choose the `.p8` file.

</td>
<td width="50%" valign="top">

**I need a new key**

Switch to **Make a new one**. In App Store Connect open **Users and Access → Integrations → Team Keys**, create a **Team** key with the **Admin** role, copy the **Issuer ID** and **Key ID**, and download the `.p8`.

</td>
</tr>
</table>

**Vendor Number** (top left of App Store Connect → **Payments and Financial Reports**):

- **Paid apps or in-app purchases:** paste it, so Daily Sales and Monthly Payouts load.
- **Free apps only:** leave it blank. Reviews, ratings, TestFlight and builds work normally.

Press **Save** (it shows "Saved"), then check the green checkmarks under the form.

![Hmunmawi Setup Step 2 - Connect App Store Connect](images/setup/setup-step2-asc.png)

## Step 3 · Alerts, then Start <sub>about 1 minute</sub>

Press **Continue** to choose your menu bar badge and Mac notifications, glance at your connected app in the preview, and press **Start**.

![Hmunmawi Setup Step 3 - Menu bar, alerts and app preview](images/setup/setup-step3-alerts.png)

---

## What you will see, and when

| When | What appears |
|---|---|
| **Right away** | Your app's name and live version, builds, ratings and reviews |
| **Tomorrow morning** | Yesterday's downloads and sales (Apple publishes the daily report the next morning) |
| **After that** | Your Win, Worry and Next in one sentence each, and quiet alerts only when something is still true minutes later |

Press **Refresh** (`⌘R`) any time to check again.

## Day-1 questions

<details>
<summary><b>I connected App Store Connect. Why is Daily Sales still $0?</b></summary>

Apple publishes yesterday's daily sales report the next morning. Your app, version, builds, ratings and reviews load right away; sales arrive with tomorrow morning's sync.
</details>

<details>
<summary><b>Why does Hmunmawi need macOS 26?</b></summary>

It uses native Swift 6 and macOS 26 APIs (see `Package.swift`). Older macOS versions cannot run the release binary.
</details>

<details>
<summary><b>Keychain or macOS permissions reset after I built from source.</b></summary>

macOS ties Keychain items and folder and automation grants to the app's code signature. Use the notarized [Release `.zip`](https://github.com/priyevsingh/hmunmawi/releases/latest) for everyday use, or sign local builds consistently with one Developer ID (`Hmunmawi --verify-secrets`).
</details>

<details>
<summary><b>Does Hmunmawi change anything in my App Store Connect account?</b></summary>

Hmunmawi reads your data. Anything that would change something in App Store Connect waits for your explicit OK, and the key stays in your Keychain.
</details>

## Ready for more?

Open **Settings → Connections** whenever you like:

| Add | You get |
|---|---|
| **RevenueCat** | Subscriptions, trials and refunds as they happen |
| **Sentry** | Crash-free sessions and freezes |
| **PostHog** | App usage |
| **ntfy** | Push alerts on your phone |
| **More connections** | Websites, search, social, mail and your own scripts |
| **X** (under *More connections*) | Your X numbers, reply ideas and (optional) [automatic unfollows](X-UNFOLLOWS.md) |

![Clean 1-app Connections view](images/setup/quickstart-connections-1app.png)

New to the app's pages? [The full guide](GUIDE.md) walks through each one.
