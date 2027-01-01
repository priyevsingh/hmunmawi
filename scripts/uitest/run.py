#!/usr/bin/env python3
"""Clicks through a sealed copy of Hmunmawi and measures it; fails on what a person would notice.

  python3 scripts/uitest/run.py [built.app] [--keep]     (about two minutes; default build/Hmunmawi.app)

The copy comes from scripts/fresh-copy.sh: its own bundle id and data folder, sample data, keys only in memory. Your
real app is never touched. Only safe buttons are pressed: anything that sends, saves a key, opens another app or
changes macOS is skipped by name. Needs Accessibility permission for the program that runs it, and an unlocked
screen. Fails on: a crash, an empty or stuck page (also after switching projects), a card that doesn't open, a total
that doesn't match the stored sample data, a freeze, or a speed limit passed (LIMITS below). Whatever a
press opens (tooltip, card, sheet, window) is closed again right after it is checked, and not closing is a failure too.
A button with no visible effect is only listed, because some rightly show nothing with sample data.
"""
import json, os, re, sqlite3, subprocess, sys, time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BASE = ROOT / "build" / "uitest"
AX = BASE / "ax"
BUNDLE = "io.github.priyevsingh.Hmunmawi.freshtest"
LIMITS = {"start s": 10, "page switch cpu s": 1.6, "open card cpu s": 1.5, "idle cpu %": 10, "freeze s": 0.5, "memory growth MB": 200}
PAGES = ["Today", "Apps", "Log", "Automations"]
PANES = ["General", "Menu bar", "Connections", "Projects", "Jobs", "Studio", "Rules", "Permissions", "Publish", "Backups", "About"]
TIP = "More information"
# Never pressed: sends, publishes, saves, installs, opens another app or a macOS panel, or ends the copy.
SKIP = re.compile(r"copy|share|export|quit|install|wall|github|safari|web ?site|web page|show me|system settings|reveal|finder|privacy|help"
                  r"|learn|docs|guide|open settings|permission|allow|grant|import|find |choose|calendar|keychain|zoom|close|minimi|full screen"
                  r"|window|update|feedback|sponsor|star|link|x\.com|menu bar|send|post|publish|submit|approve|delete|remove|connect|run|sign"
                  r"|save|key|open in|http|mail|message|notify|test|record|undo|clear|skip|pause|resume", re.I)
failures, notes = [], []
started = time.time()
only = {}         # {"HM_AX_WINDOW": "settings"} while Settings is being checked


def sh(*args, env=None, timeout=60):
    return subprocess.run([str(a) for a in args], capture_output=True, text=True, timeout=timeout, env=env)


def ax(*args):
    return sh(AX, *args, env=dict(os.environ, HM_AX_BUNDLE=BUNDLE, **only), timeout=30).stdout


def cpu(pid):
    out = sh("ps", "-o", "time=", "-p", pid).stdout.strip()
    parts = [float(x) for x in out.replace("-", ":").split(":")] if out else [0]
    return sum(v * 60 ** i for i, v in enumerate(reversed(parts)))


def memory(pid):
    m = re.search(r"Footprint: ([\d.]+) ([KMG])B", sh("footprint", pid).stdout)
    return float(m[1]) * {"K": 0.001, "M": 1, "G": 1000}[m[2]] if m else 0


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def wait_for(test, seconds):
    end = time.time() + seconds
    while time.time() < end:
        if test():
            return True
        time.sleep(0.25)
    return False


def check(ok, text):
    print(f"{time.time() - started:4.0f} s  {'ok  ' if ok else 'FAIL'}  {text}", flush=True)
    if not ok:
        failures.append(text)


def buttons(text):
    found = re.findall(r"\[(?:Button|CheckBox|RadioButton)\] (.*)", text)
    return list(dict.fromkeys(b.split(" | ")[0].strip() for b in found))


def steady(text):
    """The page's words without the parts that change by themselves."""
    return set(re.sub(r"\d+ (second|minute)s? ago|just now", "", text).splitlines())


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    app = Path(args[0]) if args else ROOT / "build" / "Hmunmawi.app"
    BASE.mkdir(parents=True, exist_ok=True)
    source = ROOT / "scripts" / "uitest" / "ax.swift"
    if not AX.exists() or AX.stat().st_mtime < source.stat().st_mtime:
        r = sh("swiftc", "-O", source, "-o", AX, timeout=180)
        if r.returncode:
            sys.exit(r.stderr)
    env = dict(os.environ, HM_FRESH_DIR=str(BASE))
    r = sh(ROOT / "scripts" / "fresh-copy.sh", app, "--reset", env=env, timeout=120)
    if r.returncode:
        sys.exit(r.stderr)
    support = BASE / "home" / "Library" / "Application Support" / "Hmunmawi-Test-fresh"
    # Two made-up projects, so switching between them is part of the run.
    projects = json.dumps([
        {"id": "ui-apps", "name": "Sample apps", "kind": "apps", "members": ["Pocket Garden", "Night Owl Timer"], "jobPrefixes": [], "includeShared": True},
        {"id": "ui-site", "name": "Hill Trails", "kind": "website", "members": ["Hill Trails"], "jobPrefixes": [], "includeShared": False}])
    support.mkdir(parents=True, exist_ok=True)
    (support / "projects.json").write_text(projects)

    began = time.time()
    binary = BASE / "HmunmawiFresh.app" / "Contents" / "MacOS" / "Hmunmawi"
    copy_env = dict(os.environ, HMUNMAWI_PROFILE="fresh", HMUNMAWI_ALLOW_SECOND_INSTANCE="1",
                    CFFIXED_USER_HOME=str(BASE / "home"), HOME=str(BASE / "home"))
    with open(BASE / "fresh.log", "w") as log:
        proc = subprocess.Popen([str(binary)], env=copy_env, stdout=log, stderr=log)
    try:
        run(proc.pid, began)
    finally:
        if "--keep" not in sys.argv and alive(proc.pid):
            proc.terminate()                     # only the copy this script started
            try:
                proc.wait(10)
            except subprocess.TimeoutExpired:
                proc.kill()
    for n in notes:
        print("note  " + n)
    print(f"\n{'FAILED: ' + str(len(failures)) if failures else 'All fine'} in {time.time() - began:.0f} s")
    sys.exit(1 if failures else 0)


def run(pid, began):
    def go(page):
        before = cpu(pid)
        pressed = ax("press", page).startswith("pressed")
        time.sleep(0.8)
        return pressed, cpu(pid) - before

    def opened(keep=()):
        return [x for x in ax("open").splitlines() if x not in keep]

    def close_all(what, button=None, keep=()):
        """Closes everything open on top of the page and proves it is gone."""
        for attempt in range(8):
            left = opened(keep)
            if not left:
                return True
            if "tooltip" in left:
                # The button that opened a tooltip also closes it; Escape only works while the copy is the app in front.
                ax("press", *button) if button and attempt % 2 == 0 else ax("escape")
            elif "sheet" in left:
                any(ax("press", w).startswith("pressed") for w in ("Cancel", "Not now", "Done", "Close")) or ax("escape")
            elif "card" in left:
                ax("press", "Close")
            else:
                ax("close-windows")
            wait_for(lambda: opened(keep) != left, 1.5)
        check(False, f"{what} closes again (still open: {', '.join(opened(keep))})")
        return False

    def tooltips(place, keep=()):
        """Opens every info tooltip in view of the driver, one at a time, and closes each before the next."""
        count, good = ax("list").count("] " + TIP), 0
        for n in range(1, count + 1):
            if not ax("press", TIP, str(n)).startswith("pressed"):
                continue
            if not wait_for(lambda: "tooltip" in opened(keep), 2):
                check(False, f"{place}: tooltip {n} opens")
                close_all(f"{place}: tooltip {n}", (TIP, str(n)), keep)
            elif close_all(f"{place}: tooltip {n}", (TIP, str(n)), keep):
                good += 1
        if count:
            check(good == count, f"{place}: {good} of {count} tooltips open and close")

    up = wait_for(lambda: "] Today" in ax("list"), 30)
    took = time.time() - began
    check(up, "the window opens")
    if not up:
        return
    check(took < LIMITS["start s"], f"opens in {took:.1f} s (limit {LIMITS['start s']})")
    # A new copy always opens with the setup sheet. Skip it first, or everything below is tested behind it.
    shown = wait_for(lambda: "Skip for now" in ax("list"), 10)
    skipped = shown and ax("press", "Skip for now").startswith("pressed") and wait_for(lambda: "Skip for now" not in ax("list"), 5)
    check(skipped, "the setup sheet opens, and Skip for now closes it")
    if not skipped:
        return
    wait_for(lambda: "Pocket Garden" in ax("list"), 15)
    if "] Got it" in ax("list"):
        ax("press", "Got it")          # the one-time "Start here" card
        check(wait_for(lambda: "] Got it" not in ax("list"), 3), "the Start here card closes")
    close_all("what the first launch shows")

    # The total on Reach is the stored sample data's total. The database is opened read only.
    total = None
    for db in (BASE / "home").rglob("*.sqlite"):
        try:
            c = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
            row = c.execute("SELECT payload FROM events WHERE kind='flow.snapshot' ORDER BY occurred_at DESC LIMIT 1").fetchone()
            c.close()
        except sqlite3.Error:
            continue
        if row:
            total = sum(s["value"] for s in json.loads(row[0])["sources"])
    go("Today")
    text = ax("list")
    check(total is not None and f"{total:,.0f}" in text, f"Reach shows the stored total ({total})")

    # Every page in every project, and back: a page never stays empty or on "Reading…".
    for project in ("All projects", "Hill Trails", "Sample apps", "All projects"):
        chose = "chose" in ax("choose", "Project", project)
        check(chose, f"switch to {project}")
        time.sleep(1)
        for page in PAGES:
            ok, used = go(page)
            text = ax("list")
            words = len(re.findall(r"\[StaticText\]", text))
            stuck = "Reading your apps" in text
            has_apps = page != "Apps" or project == "Hill Trails" or "Pocket Garden" in text
            check(alive(pid) and ok and words > 3 and not stuck and has_apps, f"{project}: {page} has its content ({words} texts)")
            if used > LIMITS["page switch cpu s"]:
                check(False, f"{project}: {page} took {used:.2f} s of processor time (limit {LIMITS['page switch cpu s']})")

    # The three big cards open, close again, and stay quick.
    go("Today")
    for card in ("Money", "Reach", "Health"):
        slow = 0.0
        for _ in range(2):
            before = cpu(pid)
            ax("press", f"Open {card}")
            time.sleep(1.2)
            slow = max(slow, cpu(pid) - before)
            check("card" in opened() and close_all(card), f"{card} opens and closes")
        check(slow < LIMITS["open card cpu s"], f"{card} opens with {slow:.2f} s of processor time (limit {LIMITS['open card cpu s']})")

    # Safe buttons on each page.
    for page in PAGES:
        go(page)
        tooltips(page)
        for b in buttons(ax("list")):
            if not b or b == TIP or SKIP.search(b) or b.split(" (")[0] in PAGES + ["Settings"]:
                continue
            before, windows = steady(ax("list")), ax("windows")
            if not ax("press", b).startswith("pressed"):
                continue
            wait_for(lambda: steady(ax("list")) != before or opened(), 0.8)
            if not alive(pid):
                check(False, f"crashed after pressing “{b}” on {page}")
                return
            changed = steady(ax("list")) ^ before
            if not changed and ax("windows") == windows:
                notes.append(f"“{b[:60]}” on {page} shows no change with sample data")
            if opened():
                close_all(f"“{b[:60]}” on {page}", (b,))
            if len(changed) > 12:
                go(page)

    # Settings: every pane has content, and every tooltip in it opens and closes. Then the window closes.
    # macOS keeps a second window off screen while another app is in front, so the copy comes to the front for this part.
    before_front = ax("front").strip()
    time.sleep(0.8)
    ax("menuitem", "Settings…")
    if wait_for(lambda: opened(), 5):
        only["HM_AX_WINDOW"] = "settings"
        last = set()
        for pane in PANES:
            picked = ax("select", pane).startswith("selected")
            wait_for(lambda: any(x.startswith(f"window {pane}") for x in opened()), 3)
            shown = steady(ax("list"))
            check(alive(pid) and picked and any(x.startswith(f"window {pane}") for x in opened()) and len(shown ^ last) > 2,
                  f"Settings: {pane} shows its own content ({len(shown)} texts)")
            last = shown
            tooltips(f"Settings: {pane}", opened())
        # Studio is off in a new copy: no page. Its switch adds the page, shows its settings, and takes both away again.
        ax("select", "Studio")
        time.sleep(0.5)
        press = lambda: ax("press", "settings.studio").startswith("pressed") or ax("press", "Studio").startswith("pressed")
        pages = lambda: "[RadioButton] Studio" in sh(AX, "list", env=dict(os.environ, HM_AX_BUNDLE=BUNDLE), timeout=30).stdout
        check(not pages(), "Studio has no page while it is off")
        check(press() and wait_for(lambda: "Video service" in ax("list"), 5), "the Studio switch shows its settings")
        only.clear()
        check(wait_for(pages, 5), "the Studio page appears in the switch")
        ok, used = go("Studio")
        check(ok and wait_for(lambda: "Three things, then you can make your first Short" in ax("list"), 5), "the Studio page shows the first-time steps")
        check(used < LIMITS["page switch cpu s"], f"Studio opens with {used:.2f} s of processor time (limit {LIMITS['page switch cpu s']})")
        only["HM_AX_WINDOW"] = "settings"
        check(press() and wait_for(lambda: "Video service" not in ax("list"), 5), "switching Studio off hides its settings")
        only.clear()
        check(wait_for(lambda: not pages(), 5), "and its page is gone")
        close_all("Settings")
    else:
        check(False, "Settings opens")
    if before_front not in ("", "0"):
        ax("front", before_front)      # and gives the screen back

    # Memory after opening and closing the same card again and again, then a quiet stretch.
    go("Today")
    start = memory(pid)
    for _ in range(10):
        ax("press", "Open Reach")
        wait_for(lambda: "card" in opened(), 2)
        close_all("Reach")
    time.sleep(2)
    grown = memory(pid) - start
    check(grown < LIMITS["memory growth MB"], f"memory grew {grown:.0f} MB over 10 rounds (limit {LIMITS['memory growth MB']})")
    before = cpu(pid)
    time.sleep(10)
    idle = (cpu(pid) - before) * 10
    check(idle < LIMITS["idle cpu %"], f"idle use {idle:.1f}% of one core (limit {LIMITS['idle cpu %']})")

    froze = []
    for db in (BASE / "home").rglob("*.sqlite"):
        try:
            c = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
            froze += [float(s) for (x,) in c.execute("SELECT subject FROM audit WHERE action='app.freeze'") for s in re.findall(r"([\d.]+) s", x)]
            c.close()
        except sqlite3.Error:
            pass
    check(not opened(), "nothing is left open")
    # The app notes anything over 0.25 s. Reading its whole window from outside, as this test does, can cause that alone.
    check(max(froze, default=0) < LIMITS["freeze s"], f"longest freeze the app logged: {max(froze, default=0)} s (limit {LIMITS['freeze s']})")
    check(alive(pid), "still running at the end")


if __name__ == "__main__":
    main()
