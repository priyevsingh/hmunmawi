<p align="center">
  <img src="images/design/x-unfollows-flow.svg" alt="X unfollows: choose, read your Following list, try three, start. Each account is checked on its own profile first." width="100%">
</p>

# X unfollows, explained

Hmunmawi can unfollow accounts on X for you, slowly and in small numbers, through **your own signed-in Safari**. It is **off until you turn it on**, and it **asks every time you turn it on**. You choose who it unfollows, you can see everything it did, and it says **Complete** when the list is used up.

> [!WARNING]
> **X's rules forbid this.** X's [automation rules](https://help.x.com/en/rules-and-policies/x-automation) don't allow scripting its website and say it can lead to the permanent suspension of your account. Use it at your own risk.

> [!IMPORTANT]
> Starting small lowers the risk but doesn't remove it. That is why it starts small (10 a day by default, 40 at most), keeps 10 or more minutes between unfollows, opens X only when it has to, and stops for the day on any sign of trouble.

## Turn it on

1. Set it up once: **Settings → Jobs → Set up…** next to *X unfollows*, or **Automations → +** (agents cannot add or start it).
2. Open **Settings → Jobs** and switch **X unfollows (automatic)** on. The **Start X unfollows** sheet opens. The switch does not move until you press **Start**.
3. Choose, then press the three buttons in order:

| Step | What happens |
|---|---|
| **Choose** | *Only people who don't follow me back*, or *A number of accounts, chosen at random*. Then how many a day, the hours it may run, an **Always keep** list, and how many of your **most recent follows** to protect |
| **1. Read my Following list** | Safari comes to the front for about a minute while your Following page is scrolled. X draws a long list only in a tab you can see, so a hidden tab would show only the first few. The list is made once and then stays as it is |
| **2. Try 3 (no unfollow)** | Three real profiles are opened and checked exactly like a real run, but nothing is clicked. It must pass before the first real run |
| **3. Start** | Switches it on. If you are resuming a paused plan the button says **Continue** |

### The settings

| Setting | Default | Limits |
|---|---|---|
| Unfollows a day | 10 | 1 to 40 |
| Only between | 10:00-20:00 | at least one hour |
| Always keep | empty | handles, comma separated |
| Protect my most recent follows | 50 | 0 to 500 |
| Random: how many accounts | 25 | 1 to 500 |
| Random: also people who follow me back | off | mutuals are left out unless you allow them |

The newest follows on your Following page are never touched: you followed them on purpose, lately.

## Every account is checked first

For each account Hmunmawi opens its profile in its own Safari tab and checks that:

- **it is the right person** (the handle in the page title matches);
- **you are signed in as you** (the Account menu names your handle);
- **the profile does not say "Follows you"** (mutuals are kept);
- **it is not a big account** (50,000 or more followers are skipped; the count is read on the profile);
- **the button says Following**, and X's confirm dialog is pressed **only if it names that exact account**.

Then the tab is closed. If X shows anything unexpected, it skips or stops rather than guessing.

## It stops itself

On any of these, it stops for the rest of the day and sends one message: a login page, a challenge, a rate limit, "Something went wrong", signed in as someone else, or **three different accounts failing in a row**. A login, challenge or rate-limit stop **two days running** **holds** it until you press **Resume**.

## See what it did

**Settings → Jobs → View list** opens the list screen.

```mermaid
stateDiagram-v2
    [*] --> NotStarted
    NotStarted --> Running: Start (after Try 3)
    Running --> Paused: you switch it off
    Paused --> Running: Continue
    Running --> Held: trouble two days running
    Held --> Running: Resume
    Running --> Complete: the list is used up
    Complete --> Running: turn it on again (new plan)
```

| Tab | Shows |
|---|---|
| **Done** | Who was unfollowed, and when |
| **Next up** | The next 25, in order. Press **Keep** on anyone to remove them before they are reached |
| **Skipped** | Who was skipped and why (a mutual, a big account, already not followed, a profile that would not load) |
| **Keep** | Your Keep list. Add or remove handles |

In the list screen a paused plan shows **Resume…**, which opens the same sheet (its button says **Continue**). The header shows the status (**Not started, Running, Paused, Held, Complete**), a progress bar, today's count and the settings in use. **Bring in progress** takes the done and skipped accounts of an earlier run (a JSON file with `done` and `skipped` lists, or a plain list of handles), matched by handle, so nobody is offered twice.

## Other sources

With `source=bot` the list comes from Grok Bot's unfollow file instead of your Following page; the criteria and protect-recent settings do not apply to that file. See [X, technical](X-TECHNICAL.md).

## Off stays off

Hmunmawi never switches X unfollows on by itself: not after an update, not after a rebuild, not after a restart. Turning it on shows the sheet again, filled in from your last plan. When the list is used up it says **Complete** (and sends one message); turning it on again starts a new plan.

## For agents

An agent can read it and pause it. It cannot add, change or start it, and it can resume only a plan you paused.

```sh
hm unfollow-status                          # status, settings, progress
hm unfollow-list which=next limit=50       # done | next | skipped | keep
hm routine-pause id=<routine id> --agent "<name>" --reason "..."
```

The lists and the plan live in `~/Library/Application Support/Hmunmawi/x-unfollows/<routine id>.json`.

## Opening X as little as possible

Reading your Following list happens only when you press **Read my Following list**. A real run opens one profile at a time, a few a day. If another reader (a bot, or your Mac job) already refreshed your X numbers in the last 6 hours, Hmunmawi's own X read skips opening X. See [X, technical](X-TECHNICAL.md).

## Troubleshooting

<details>
<summary><b>"X didn't show your Following list"</b></summary>

Check you are signed in to x.com in Safari as the handle set in **Settings → General → X numbers**, that Safari's **Develop → Allow JavaScript from Apple Events** is on, and leave Safari in front until the minute is over.
</details>

<details>
<summary><b>"Waiting for a try-out"</b></summary>

A real run waits for **Try 3 (no unfollow)** to pass on the current list. Reading a new list resets it.
</details>

<details>
<summary><b>It says Held</b></summary>

A hard stop happened two days running (a login page, a challenge or a rate limit). Open X in Safari, make sure it is fine, then press **Resume**.
</details>

<details>
<summary><b>The list is shorter than I expected</b></summary>

Your Keep list, your most recent follows and (in random mode) people who follow you back are left out on purpose. The note after reading says how many accounts were read.
</details>
