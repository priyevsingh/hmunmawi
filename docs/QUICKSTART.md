# 1 iOS App in 5 Minutes (Quickstart)

Only tracking an iOS/macOS app on the App Store? Start here.

> [!NOTE]
> **What you do NOT need:** Private Workspace, Cloudflare, Vercel, Google Search Console, Bing, X, Grok Bot, Zoho Mail, or Python scripts. All of those are 100% optional and tucked away under **More connections** until you want them.

```mermaid
flowchart LR
    A["1. Download Release .zip\nDrag Hmunmawi.app to /Applications"] --> B["2. Step 2: App Store Connect\nAllow + Issuer ID, Key ID, .p8"]
    B --> C["3. Free or Paid?\nVendor Number optional for free apps"]
    C --> D["Live Immediately!\nReviews, Ratings & Builds now;\nDaily Sales tomorrow morning"]
```

## 1. Install (macOS 26 Tahoe or later)
1. Download `Hmunmawi-x.y.z.zip` from [GitHub Releases](https://github.com/priyevsingh/hmunmawi/releases/latest) (Developer ID signed and notarized).
2. Unzip and drag **Hmunmawi.app** into `/Applications`, then open it.

*(Want Claude Code, Cursor, or Codex to finish setup for you? Follow [docs/AGENT-SETUP.md](AGENT-SETUP.md).)*

![Hmunmawi Setup Step 1 - Welcome](images/setup/setup-step1-welcome.png)

## 2. Connect App Store Connect (takes ~2 minutes)
When the 3-step Setup wizard opens:
1. Click **Continue** to reach **App Store Connect**.
2. Click **Allow App Store Connect**, then either:
   - **Already have a key?** Click **Find my key** (scans Downloads/Keychain) or paste your **Issuer ID**, **Key ID**, and choose the `.p8` file.
   - **Need a new key?** Switch to **Make a new one**, open App Store Connect -> **Users and Access -> Integrations -> Team Keys**, create a **Team** key with the **Admin** role, copy the **Issuer ID** + **Key ID**, and download the `.p8` file.
3. **Vendor Number** (top-left of App Store Connect -> **Payments and Financial Reports**):
   - **Paid / IAP apps:** Paste your Vendor Number so Daily Sales and Monthly Payouts load.
   - **Free apps only (no Paid Applications Agreement yet):** Leave Vendor Number blank. Reviews, ratings, TestFlight, and builds still work normally.
4. Click **Save** and verify the green checkmarks under the form.

![Hmunmawi Setup Step 2 - Connect App Store Connect](images/setup/setup-step2-asc.png)

## 3. Alerts & Preview
Click **Continue** to set your menu bar badge and Mac notifications, preview your connected app, and click **Start**.

![Hmunmawi Setup Step 3 - Menu bar, alerts and app preview](images/setup/setup-step3-alerts.png)

---

## Day-1 Troubleshooting & FAQ

- **I connected App Store Connect - why is Daily Sales still `$0`?**
  Apple publishes yesterday's daily sales report the next morning. Your app name, live version, builds, ratings, and reviews load right away; sales arrive with tomorrow morning's sync. Click **Refresh** (`Cmd+R`) anytime to re-check.
- **Why does Hmunmawi require macOS 26 (Tahoe) or later?**
  Hmunmawi uses native Swift 6 + macOS 26 APIs (`Package.swift`). Older macOS versions cannot run the release binary.
- **Why did Keychain / macOS permissions reset after I built from source?**
  macOS ties Keychain items and folder/automation grants to the app's code signature. Always use the notarized [Release `.zip`](https://github.com/priyevsingh/hmunmawi/releases/latest) for everyday use, or sign local builds consistently with one Developer ID (`Hmunmawi --verify-secrets`).
- **Ready for more later?**
  Open **Settings -> Connections** anytime to add `RevenueCat` (subscriptions), `Sentry` (crashes), `PostHog` (app usage), `ntfy` (phone push alerts), or expand **More connections** for websites and scripts.

![Clean 1-app Connections view](images/setup/quickstart-connections-1app.png)
