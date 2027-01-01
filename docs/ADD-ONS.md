# Writing an add-on

An add-on connects Hmunmawi to one service. It is a small program, in any language, that talks to the app with one line of JSON at a time over standard input and output. The app starts it, asks it to check for news on a schedule, and runs its actions when a rule or you ask.

Add-ons never see your keys and can't reach the internet on their own: they ask the app to make each web request, and the app only sends it to the hosts the add-on declared.

## What the built-in add-ons cover

The full list of what Hmunmawi does is in [CAPABILITIES.md](CAPABILITIES.md). Hmunmawi ships with these add-ons (every folder in `AddOns/`). Together they cover your Apple apps, your websites and search, YouTube and X, crashes, subscriptions, alerts and your own scripts and Mac jobs.

| Add-on | What it does for you |
|---|---|
| App Store Connect | Reviews, icons, version status, daily downloads and proceeds, hourly |
| RevenueCat | Active subscriptions, trials, MRR and 28-day revenue |
| PostHog | Daily active users |
| Sentry | Sessions and crashes each day (crash-free rate) and, with the `event:read` scope, your open problems, every 30 minutes |
| Cloudflare | Website visitors each day, today's Workers requests against the free 100,000 a day (every 15 minutes), and, with a Worker name, whether production runs your branch's newest commit (read only) |
| Vercel | Website visitors and page views (Web Analytics), multi-project deploy health (comma-separated project IDs); Redeploy only after your OK |
| Google Search Console, Bing Webmaster Tools | Search clicks, impressions, top searches and pages (Search Console: 50 pages with their average position) |
| YouTube | Subscribers, views and newest videos. A Google sign-in file from an OAuth app still in "Testing" stops working after 7 days (Google expires its refresh token); the Key watch routine tells you when that happens |
| X | Followers, views and engagement from your X file (checked every 30 minutes; Hmunmawi's own Safari read refreshes it at most every 6 hours); no key needed |
| X (official API) | Followers, and views and engagement of your last 7 days' posts, with your own Bearer Token; one paid read a day at most, X charges you for it |
| Script feed | Anything your own scripts print: numbers, plans and to-dos for Shorts, Reels, carousels, Reddit, Discord, X posts and articles ([how](SCRIPT-FEED.md#post-ideas-and-to-dos)) |
| Mac jobs | Your scheduled Mac jobs: runs, failures, Run now and Pause |
| iMessage, ntfy | Alerts to your phone |

Hmunmawi tracks, plans, queues and reminds. It uploads a video to YouTube only after you approve that video (Studio, off by default), and never posts to Instagram, Reddit, Discord or X for you, and anything that changes something waits for your OK.

The Search Console and Bing add-ons only read: submitting pages or sitemaps to search engines is left to your own scripts. A few things are fed without an add-on, through files your scripts write: the Search health card, job lists on the Automations map, AI usage and the X file. See [Hand-off files](PRIVATE-WORKSPACE.md#hand-off-files).

## Notes on some built-in add-ons

**Vercel** (`AddOns/vercel`). Settings: project name or ID (or a comma-separated list of project names/IDs for multiple sites), Team ID (optional, `team_…`), the website name to show,
a GitHub repository (`owner/name`, optional; read from the project's Git link when empty), the production branch
(optional; Vercel's own when empty), an access token (Vercel → Account Settings → Tokens, scoped to the team that owns
the project) and an optional GitHub token (fine-grained, read-only Contents and Actions, only for a private repository; Actions lets it read failing checks; **Find my key** can pull this from `gh` CLI's Keychain entry or `.env`). In Settings → Connections → Vercel, **Detect from repo…** fills Project ID, GitHub repo, and production branch automatically from `.vercel/project.json` and `.git/config`.
Hosts: `api.vercel.com` and `api.github.com`; each token may only go to its own host (`secretHosts`).
- Every 15 minutes: for each project, the newest production deploy (`GET /v9/projects/{id}`, `GET /v7/deployments?target=production`),
  the branch's newest commit from GitHub (`GET /repos/{owner}/{repo}/commits/{branch}`, no token for a public repo)
  and any deploy for that commit (`GET /v7/deployments?sha=…`), as separate `deploy.snapshot` events. With a GitHub repository set, the same
  event carries the repository's failing checks (see **Repository checks** below).
- Every 3 hours: visitors and page views for 7 and 28 days and visitors per day per project, from Vercel Web Analytics
  (`GET /v1/query/web-analytics/visits/count` and `/visits/aggregate?by=day`), as cards on the Reach page (`vercel-visitors-<id>`). A plan or
  project without Web Analytics only skips this card.
- One action, `vercel.redeploy`: matches the target project and deploys the branch's newest commit to production (`POST /v13/deployments` with
  `gitSource`; refused if the branch moved since you approved), or rebuilds a given deployment (`deploymentId`). It
  runs only after the owner's OK in Log → Waiting (put there by Watch my services or `hm deploy-redeploy`).

**Cloudflare** (`AddOns/cloudflare`, 0.3.2). Also, with the Account ID set, every 15 minutes it counts today's Workers requests (all Workers of the account, UTC day) against the free plan's 100,000 a day and emits `quota.snapshot`; the app puts it in the request-limit list (key needs Account → Account Analytics → Read; without it the row says so). Settings: Account ID, Zone ID and website name (visitors), and for deploy status the Worker
name (`name` in wrangler.jsonc; comma-separated for several sites), a GitHub repository (`owner/name`, optional), the production branch (optional, `main` when empty),
the API token (Analytics Read, plus Account → Workers Scripts → Read for deploys) and an optional GitHub token (private repository only: fine-grained, read-only Contents and Actions). Hosts:
`api.cloudflare.com` and `api.github.com`; each token may only go to its own host (`secretHosts`). Read-only.
- Every 15 minutes, per Worker: the newest deployment (`GET /accounts/{account}/workers/scripts/{script}/deployments`, first item = the one serving traffic:
  `id`, `created_on`, `annotations["workers/message"]`) and the branch's newest commit from GitHub, as a `deploy.snapshot` with `provider: "cloudflare"`.
  Which commit production runs: a commit id in the deploy message when there is one (`wrangler deploy --message "$GITHUB_SHA"`), otherwise a deploy made after
  the branch's newest commit counts as running it; an older deploy means "behind" after the grace period. A Worker deployment has no building or failed
  state, so a build that failed in CI shows as "behind", and the warning points to the GitHub Actions run (no Redeploy: nothing to approve).
- Every 3 hours: the visitors card (zone analytics) and the token expiry check, as before.

**Repository checks** (both website connections, `RepoChecks` in HmunmawiPluginKit). With a GitHub repository set, each deploy read also reads the
newest 50 workflow runs (`GET /repos/{owner}/{repo}/actions/runs?per_page=50`; token first, then without one for a public repository). For each
workflow and branch the newest finished run decides; only the production branch and branches with an open pull request count (GitHub lists a run's
pull requests only while they are open, so a merged or closed branch never stays red). A failed, timed-out or start-up-failed run is red. The
`deploy.snapshot` gets `checks_read` (false when GitHub refused: a private repository and a token without Actions: Read) and `checks_red`
(`workflow`, `branch`, `sha`, `pr`, `url`; at most 10). **Watch my services** tells each red check once per commit and once when it stops failing;
`hm services` lists them for agents.

**Sentry** (0.3.0). Every 30 minutes. Strictly **read-only**: besides sessions (production builds only; the toggle *Also count TestFlight sessions* adds TestFlight) with crash-free rate and the people who crashed (`users`, `crashed_users`), it reads your unresolved issues of the
last 14 days (`GET /api/0/organizations/{org}/issues/`, up to 50) as one `issues.snapshot`
event: errors from the `production` environment (plus `testflight` with the toggle) of projects that had app sessions, and uptime issues from any environment.
Each issue lists its versions (`releases`, from `GET …/events/`). Hmunmawi then leaves out, in both figures and issues, a version that App Store Connect
still showed as unreleased after that day (`ReleaseEvidence`); without that proof it counts. That needs the token's `event:read` scope; without it the issues part is skipped (noted in the add-on's log)
and the crash numbers still arrive. Cron / monitor check-in issues are left out unless *Also show Sentry Cron monitor issues* is on. `hm services` ranks open issues by triage priority (non-hang crashes/uptime issues first, hangs next, and aggregate `mac-jobs-ok` rollups last) with `is_hang` and `is_aggregate` flags.

**Google Search Console.** Reads 50 top pages (by clicks) with their average position, so Next steps can name pages
that rank on Google's first page but get under half your site's own click rate. The 7-day and 28-day windows end on
Google's latest available day, the same way Bing ends on Bing's latest day.

## The folder

An add-on is a folder named `<id>.hmplugin` with two files:

```
my-service.hmplugin/
├── manifest.json
└── my-service-addon        # the program (any language; must be executable)
```

Put it in `~/Library/Application Support/Hmunmawi/Add-ons/`. Hmunmawi finds it at the next launch and shows it in Settings → Connections, waiting for your approval. Built-in add-ons live inside the app bundle and follow the same rules, except that they keep their approval when an app update changes them.

## manifest.json

```json
{
  "id": "my-service",
  "name": "My Service",
  "version": "0.1.0",
  "protocol": 1,
  "executable": "my-service-addon",
  "summary": "Reads daily signups from My Service.",
  "poll": { "everySeconds": 3600 },
  "emits": ["signups.daily"],
  "actions": ["notify"],
  "permissions": {
    "hosts": ["api.my-service.com"],
    "secrets": ["apiKey"],
    "mac": []
  },
  "settings": [
    { "key": "project", "label": "Project name", "type": "text", "required": true },
    { "key": "apiKey", "label": "API key", "type": "secret", "required": true }
  ]
}
```

| Field | Meaning |
|---|---|
| `id` | Lowercase letters, digits, dots or dashes; up to 64 characters. A few names the app uses itself (such as `mail`, `live` or `ai`) are refused. |
| `protocol` | Must be `1`. |
| `executable` | A file name inside the folder (no slashes). |
| `poll.everySeconds` | How often the app asks for news; at least 60. Leave `poll` out if the add-on only acts. |
| `emits` | The kinds of event it may send (exact names like `signups.daily`). Events of any other kind are dropped and noted in the activity log, so list every kind your `poll` returns. `"*"` (any kind) is allowed only for the bundled script feed. Shown to the user at approval. |
| `actions` | Names of things it can do, such as `notify`; rules can use them. |
| `permissions.hosts` | Exact host names it may call, https only. |
| `permissions.secrets` | Names of the keys it may use in requests (stored in the Keychain). |
| `permissions.secretHosts` | Optional: which of the hosts each key may go to, such as `{ "apiKey": ["api.my-service.com"] }`. A key not listed may go to any host in `permissions.hosts`. |
| `permissions.mac` | Abilities only the signed app may use, such as `messages.send`. |
| `settings` | Fields shown in Settings → Connections. `type` is `text`, `number`, `toggle` or `secret`. Secret fields go to the Keychain; the others are sent to the add-on. |

Everything under `permissions`, and the `emits` list, is shown to the user before they approve the add-on. If any file in the add-on's folder changes later, the add-on waits for approval again. It runs from a read-only copy the app keeps, inside a sandbox: it can read its own folder, write only its own state folder, and has no network of its own. A link inside the folder that points outside it is refused.

## The conversation

Each message is one line of JSON. A request has an `id` and a `method`, and is answered by a message with the same `id` and either a `result` or an `error` (`{"code": "...", "message": "..."}`, and optionally `"retryAt"`, seconds since 1970).

**From the app to your add-on:**

| Method | Params | Answer with |
|---|---|---|
| `initialize` | `{"settings": {...}}` (plain settings, never secrets) | `{"protocol": 1}` |
| `ping` | | `"pong"` |
| `poll` | | `{"events": [ ... ]}` (see below) |
| `act` | `{"action": "notify", "params": {...}}` | any JSON result |

**From your add-on to the app:**

| Method | Params | You get back |
|---|---|---|
| `http` | `{"method": "GET", "url": "https://api.my-service.com/...", "headers": {"Authorization": "Bearer {{secret:apiKey}}"}, "body": "..."}` | `{"status": 200, "headers": {...}, "body": "..."}` (`bodyBase64` for binary responses) |
| `mac` | `{"ability": "messages.send", "params": {...}}` | the ability's result |

Write `{{secret:NAME}}` in a header or the body wherever a key belongs; the app fills it in. The add-on never receives the value. Anything the add-on writes to standard error goes to its log file.

### Events

`poll` returns a list of events, the facts your add-on found:

```json
{
  "kind": "signups.daily",
  "app": "My App",
  "payload": { "day": "2026-11-02", "signups": 42 },
  "occurredAt": 1793577599999,
  "dedupeKey": "signups-my-app-2026-11-02"
}
```

- `kind`: what happened, as `area.what` (look at the built-in add-ons for kinds the app already understands, such as `revenue.purchase`, `review.new` or `crash.daily`).
- `app`: which of the user's apps it is about, if any.
- `occurredAt`: Unix time in milliseconds.
- `dedupeKey`: the same fact always gets the same key, so sending it twice stores it once.

## Swift: the easy way

Swift add-ons can use `HmunmawiPluginKit`, which handles the conversation:

```swift
import HmunmawiPluginKit

struct MyService: HmunmawiPlugin {
    func poll(core: Core) async throws -> [PluginEvent] {
        let r = try await core.http(HTTPRequestSpec(
            url: "https://api.my-service.com/signups",
            headers: ["Authorization": "Bearer {{secret:apiKey}}"]))
        // … read r.body and turn it into events
        return []
    }
}

await PluginRuntime.run(MyService())
```

`Tests/TestPlugin/main.swift` is a complete small example, and every folder in `AddOns/` is a real one.

## Sharing it

Publish your add-on in your own repository with build instructions. To propose it as a built-in add-on or share what you built, start a thread in [Add-ons, Scripts & MCP](https://github.com/priyevsingh/hmunmawi/discussions/categories/add-ons-scripts-mcp) first; see [CONTRIBUTING.md](../CONTRIBUTING.md).
