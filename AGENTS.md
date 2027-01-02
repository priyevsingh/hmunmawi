# Notes for AI coding agents and contributors

Hmunmawi is a calm, local-first Mac command center for indie developers running Apple apps and website projects: it reads your numbers, tells you what matters, and asks before it acts. Users' guide: [README.md](README.md).

> **Setting up Hmunmawi for a user's own iOS/macOS app (not editing Hmunmawi's source code)?**
> Follow [docs/AGENT-SETUP.md](docs/AGENT-SETUP.md) and [docs/QUICKSTART.md](docs/QUICKSTART.md) instead of the contributor rules below.

## Keep developer location private

- Never mention or infer a developer's personal location (city, state, region, or country) or personal initials in any public copy: documentation, websites, app UI, App Store metadata, posts, pitches, release notes, or structured data. Keep descriptions focused on the product and indie software development without geographic references.

## Build and test

- macOS 26+, Xcode 26+ (Swift 6). `swift test` runs the full suite; `scripts/make-app.sh` builds `build/Hmunmawi.app` with every connection (add-on).
- Tests must pass before a change is proposed. Add tests for any new rule, parser, routine kind, agent command, or security check.
- `swift test` runs as the `unittest` profile: keys in memory, isolated data folder. It never touches a real setup.
- Try a new user's first run with `scripts/fresh-copy.sh build/Hmunmawi.app --reset --launch` (own bundle id, own home folder). Never stop or replace someone's running copy of the app.
- Worker tests (Node.js): `node Tests/Worker/asc_webhook_test.mjs` and `cd Tests/Worker && npm test`.

## Read before you change anything

This page is short on purpose: some tools cut long rule files.

| Your work | Read |
|---|---|
| Finding code, `hm` and MCP, releases, connections, routines, commands | [docs/agents/CODEBASE.md](docs/agents/CODEBASE.md) |
| Any change: security, privacy, Mac permissions, capability list, earnings, branches | [docs/agents/RULES.md](docs/agents/RULES.md) |

## Always
- No secrets, real data, personal paths or location details anywhere. This repository is public.
- Own branch, signed-off commits, never straight to `main`.
- Nothing writes to external accounts without the owner's approval. Only the coordinating session releases.
- Studio (off by default) may be prepared by an agent, never published or paid for by one: the Yes, Google Flow and its settings are the owner's ([docs/GUIDE.md](docs/GUIDE.md#you-decide-your-agent-helps)).
- Apple native frameworks only (plus the pinned Sparkle). No new dependencies.
- Never show a wrong, partial, stale or mislabelled earnings number.
- Docs changes keep [docs/CAPABILITIES.md](docs/CAPABILITIES.md) complete.

## Before you finish

- [ ] `swift test` passes (`0` failures).
- [ ] Docs updated if behaviour changed (`README.md`, `PRIVACY.md`, `SECURITY.md`, `CHANGELOG.md`, `docs/`, `AGENTS.md`).
- [ ] Doc pictures: avoid unnecessary churn for minor copy tweaks; blur **only** sensitive/financial/unreleased items when refreshing real-Mac captures.
- [ ] No real data, keys, personal paths, or developer location references anywhere in the diff.
- [ ] UI changes checked in light and dark mode, small and large window sizes.
- [ ] Small commit, concise imperative subject (~70 chars), explain why in the body, signed off with `git commit -s` ([CONTRIBUTING.md](CONTRIBUTING.md)).
