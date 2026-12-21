# Claude & AI Agent Instructions for Hmunmawi

Choose the path that matches what the user asked you to do:

## 1. Setting up or using Hmunmawi for the user's own iOS/macOS app?
Read **[docs/AGENT-SETUP.md](docs/AGENT-SETUP.md)** and **[docs/QUICKSTART.md](docs/QUICKSTART.md)** first.
- Install the signed **Release `.zip`** into `/Applications` (or run `scripts/make-app.sh` if building from source) - **never** run bare `swift build` / `swift run` to use Hmunmawi, because add-ons and `hm` require the `.app` bundle.
- Start with `hm doctor` and guide the user through the one-time **Allow** / **Approve** clicks in the app.

## 2. Contributing code to the `hmunmawi` repository itself?
Read [AGENTS.md](AGENTS.md), [CONTRIBUTING.md](CONTRIBUTING.md), and [docs/RELEASING.md](docs/RELEASING.md) before changing code here.

### Mac test before publish (Hmunmawi repo releases only)
Before publishing ANY `priyevsingh/hmunmawi` release:
- Install the exact final signed and notarized build from `scripts/release.sh` and test it thoroughly (every changed page/popover/sheet via Accessibility, layout, wording, values vs source data, What's New, logs, connections green, `swift test`).
- Write a signed-off `build/mac-test-<version>.record` (`scripts/mac-test-record.template`) bound to that zip's sha256, version, and build; `scripts/publish-release.sh` refuses without it.
- Order: `scripts/merge-pr.sh` -> `scripts/release.sh` -> Mac test -> `scripts/publish-release.sh`.
- **Quit before install (keep user out of the loop):** Whenever installing a new build into `/Applications/Hmunmawi.app`, always terminate any running `Hmunmawi` instance directly with `pkill -x Hmunmawi 2>/dev/null || true; sleep 1` (never `osascript -e 'tell application "Hmunmawi" to quit'`, which triggers the `"Quit Hmunmawi?"` confirmation modal and blocks) before `rm -rf /Applications/Hmunmawi.app && ditto build/Hmunmawi.app /Applications/Hmunmawi.app && open /Applications/Hmunmawi.app`. Never ask the user to quit manually.
