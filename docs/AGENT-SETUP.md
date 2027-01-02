# Setting Up Hmunmawi with an AI Agent (Claude Code, Cursor, Codex)

Give this guide to your coding agent when you want it to help connect and inspect your iOS/macOS app in Hmunmawi.

> [!WARNING]
> **Do NOT run bare `swift build` or `swift run` to use Hmunmawi.**
> Add-ons (`App Store Connect`, `RevenueCat`, `Sentry`, etc.) and the `hm` CLI only work inside a full `.app` bundle (`Bundle.main.resourceURL/Add-ons`). Always install the notarized `.zip` from [GitHub Releases](https://github.com/priyevsingh/hmunmawi/releases/latest) into `/Applications` (or build a bundle with `scripts/make-app.sh`).

## Copy-Paste Starter Prompt for Your Agent

> *"Help me set up Hmunmawi (`/Applications/Hmunmawi.app`) for my iOS app by following `docs/AGENT-SETUP.md`. I only want App Store Connect right now (no Private Workspace, website, or social scripts). Run `hm doctor`, tell me any button I need to click in the app, and verify when my app shows up."*

## Who does what

| | 🧑 You (a few clicks) | 🤖 Your agent (everything else) |
|---|---|---|
| **Install** | Install the notarized `.zip`, open the app once | Checks `hm doctor` and tells you what is missing |
| **Allow** | Press **Allow App Store Connect** and **Approve** in **Log -> Needs OK** (or the Menu Bar) | Stages the keys (`hm set-key ... value=- < file`), never prints them |
| **Check** | Look at the green checkmarks | Runs `hm doctor`, `hm status`, `hm review-list` |
| **Later** | Switch things on in **Settings → Jobs** | Reads and reports (`hm unfollow-status`, `hm routine-list`), can pause a job; never starts one |

> [!IMPORTANT]
> **Guard rails for agents:** never run bare `swift build` / `swift run`; never put a secret on a command line or in chat; never start automatic X unfollows, add a routine that acts on an outside account, or approve your own change. Those are the owner's clicks, in the app. Approving a key is always the owner's click, even in Full Autopilot.

## Agent Quick Reference (MCP & CLI)

| Intent | Read-Only (Instant) | Approval-Gated (`Log -> Needs OK`) |
|---|---|---|
| **Setup & Health** | `hm doctor`, `hm status`, `hm services` | `hm set-key connection=<id> field=<key> value=-` |
| **Apps & Reviews** | `hm review-list`, `hm data-read` | `hm_act` (`review-reply`, `shield-fix item=submit`) |
| **Routines & Jobs** | `hm routine-list`, `hm usage`, `hm unfollow-status` | `hm_change` (`routine-add`, `routine-remove`, `set`) |
| **Web & Outreach** | `hm deals-list`, `hm deals-links`, `hm subscribers-list` (once you allow it) | `hm_act` (`deploy-redeploy`, `outreach-send`, `release-notify-draft`) |
| **Studio** (when on) | `hm studio-status`, `hm studio-topics`, `hm studio-prompt`, `hm studio-preview`, `hm studio-results`, `hm studio-cost`, `hm studio-verify`; also no approval needed: `studio-new`, `studio-clips-add`, `studio-check`, `studio-finish` (`hm_act`) | `hm_act` (`studio-publish`, `studio-generate`: the owner decides on the Studio page) |

Studio is the one area where some steps have no command at all: the Yes for an upload or a paid step, starting anything on Google Flow, changing a scheduled Short and the settings are the owner's. If `hm studio-status` says it `needs_the_owner`, tell them: a note on their screen says what to do. See the [Studio guide](GUIDE.md#you-decide-your-agent-helps).

## How the Human + Agent Handoff Works

Hmunmawi protects your keys and App Store Connect account: an agent can read everything and stage key updates, **but only you can click Allow and Approve in the app**.

```mermaid
sequenceDiagram
    actor Human
    participant App as Hmunmawi.app
    participant CLI as hm CLI / MCP
    participant Agent as Claude / Cursor

    Human->>App: 1. Launch /Applications/Hmunmawi.app once
    Human->>App: 2. Settings -> Rules -> Agents -> Install / Copy MCP
    Human->>App: 3. Click "Allow App Store Connect" in Setup or Connections
    Agent->>CLI: 4. Run `hm doctor` (read-only setup check)
    CLI->>Agent: Reports missing field keys (`issuerID`, `keyID`, `privateKey`) and whether `vendorNumber` is still empty
    Agent->>CLI: 5. Pipe key via stdin (`hm set-key ... value=- < AuthKey.p8`)
    CLI->>App: Parks secret change in Log -> Waiting
    Human->>App: 6. Click "Approve" in Log -> Waiting
    Agent->>CLI: 7. Run `hm doctor` & `hm review-list` -> Ready!
```

## Step-by-Step Setup

### 1. Human: Install & Enable Agent Access (once)
1. Install `/Applications/Hmunmawi.app` from [Releases](https://github.com/priyevsingh/hmunmawi/releases/latest) and open it once (creating `~/Library/Application Support/Hmunmawi/agent/`).
2. In Hmunmawi, open **Settings -> Rules -> Agents**:
   - Click **Install** to symlink `hm` at `~/.local/bin/hm`.
   - Or click **Copy MCP setup** and run the `claude mcp add hmunmawi -- ... mcp` command in Terminal.
3. Click **Allow App Store Connect** in the Setup wizard (or **Settings -> Connections -> App Store Connect**).

![Hmunmawi Rules - Agents Install hm and Copy MCP setup](images/setup/quickstart-agent-buttons.png)

### 2. Agent: Check Setup (`hm doctor`)
If `~/.local/bin` is not in `$PATH`, add `export PATH="$HOME/.local/bin:$PATH"` to `~/.zshrc` or call `/Applications/Hmunmawi.app/Contents/Helpers/hm` directly:

```sh
hm doctor
```

`hm doctor` returns:
- `ready_for_1_app`: whether App Store Connect is approved and all required fields are saved
- `missing_fields`: exact `key` names of required fields that are still empty (`issuerID`, `keyID`, `privateKey`)
- `vendor_number_missing`: `true` until a Vendor Number is saved (optional for free apps)
- also returned: `asc_allowed`, `asc_connected`, `apps`, `apps_count`, `waiting_set_key_count`, `cli_link_installed`, `is_demo`
- `next_step`: plain-English instruction on what is missing or waiting for click

### 3. Agent: Send Keys Safely Without Printing Secrets in Chat
Agents never accept secrets through MCP (`hm_act` rejects `set-key`). Always pass secrets on **stdin** via CLI redirection (`<`), never on the command line or echoed in chat:

```sh
hm set-key connection=appstoreconnect field=privateKey value=- < ~/Downloads/AuthKey_ABC123.p8
```

After each `hm set-key`, Hmunmawi parks the request in **Log -> Needs OK** (also accessible from the Menu Bar). Ask the user to click **Approve** there (the UI masks secrets automatically while confirming). Both the main window (`⇧⌘R` Check all) and Menu Bar show synchronized progress while sources refresh.

### 4. Verify
Run `hm doctor`, `hm status`, or `hm review-list`:
- Daily Sales & Payouts require `vendorNumber` (optional for free apps with no Paid Apps agreement) and land the morning after connecting.
- For troubleshooting keys anytime, run `/Applications/Hmunmawi.app/Contents/MacOS/Hmunmawi --verify-secrets`.
- Ignore [docs/PRIVATE-WORKSPACE.md](PRIVATE-WORKSPACE.md), [docs/SCRIPT-FEED.md](SCRIPT-FEED.md), Cloudflare, Vercel, and X setup unless the user explicitly asks to add websites or custom scripts.

## After setup: what you can ask your agent

| Ask | What happens |
|---|---|
| "What needs me today?" | Reads `hm status` and what is waiting in Log |
| "What is broken?" | Reads `hm services` (crashes, deploys, failing checks) |
| "Reply to my newest review" | Drafts it; it is posted only after you approve |
| "Remind me every Monday to check sales" | Asks to add a routine; it waits for you unless your rules allow it |
| "Prepare a Short about my app" | Only once you switch Studio on. It can prepare one; you watch it and say yes |

Studio is off until you switch it on in the app. Read [Before you switch it on](GUIDE.md#before-you-switch-it-on) first, and have your agent tell you about account risk and money.
