#!/usr/bin/env python3
"""Zoho Mail through Claude Code's Zoho Mail MCP connection, instead of a Safari tab.

Zoho's MCP server only answers the OAuth login Claude Code holds, so every call here is one short headless Claude Code
run (`claude -p`, Haiku, only the Zoho server loaded, only the named Zoho tools allowed, no built-in tools). The mail
data is taken from the raw tool results in the run's event stream, never from the model's own words, so nothing is
retyped by the model. A run lists or reads mail (messages stay unread) or sends ONE mail; it never moves, flags or
deletes anything.

Sending is checked before it happens: a PreToolUse hook compares the send call's arguments with the approved mail
(to, subject, text, from, reply headers) and blocks the call unless they match exactly, and it allows one send per run.

When Claude can't be used (the AI pause policy says the Claude account is paused at its session or weekly limit, the
run hits a usage limit, or the Zoho connection isn't signed in), it fails with a reason the caller shows, and the caller
falls back to its Safari reader or sender.

  python3 zoho_mcp.py status                    -> {"ok": true} or {"ok": false, "kind": ..., "reason": ...}
  python3 zoho_mcp.py list [--limit 60]         -> {"ok": true, "messages": [...]}
  python3 zoho_mcp.py texts ID [ID ...]         -> {"ok": true, "texts": {id: {html, from, message_id, in_reply_to, refs, auth}}}
  python3 zoho_mcp.py send --to A --subject S --body-file F --from A [--in-reply-to M] [--references R]
                                                -> {"ok": true, "message_id": ...}

Environment: ZOHO_MCP_SERVER (default zoho-mail: the server's name in ~/.claude.json), ZOHO_MCP_CLAUDE (path to the
claude binary), ZOHO_MCP_CONFIG_DIR (CLAUDE_CONFIG_DIR for the run; unset = Claude Code's default login),
AI_POLICY_SCRIPT (ai_policy.py to ask before running; unset = no pause check), ZOHO_MCP_MODEL (default haiku).
Runs on macOS's /usr/bin/python3 (3.9): standard library only.
"""
from __future__ import annotations

import argparse
import html
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime, timedelta, timezone

SERVER = os.environ.get("ZOHO_MCP_SERVER", "zoho-mail")
MODEL = os.environ.get("ZOHO_MCP_MODEL", "haiku")
PREFIX = "mcp__" + SERVER + "__"
LIST_FIELDS = "messageId,threadId,folderId,subject,fromAddress,toAddress,receivedTime,status"
SYSTEM = ("You run Zoho Mail tool calls for a script. Call exactly the tools named, with exactly the arguments given "
          "(copy the JSON as is), all in parallel in one turn. Do not call anything else. Then reply DONE.")
LIMIT_RE = re.compile(r"usage limit|limit reached|hit your .{0,20}limit|session limit|weekly limit|rate.?limit|"
                      r"resets? (at|in|on)|out of (extra )?usage|credit balance", re.I)
AUTH_RE = re.compile(r"\b(401|unauthori[sz]ed|re-?auth|needs? auth|not authenticated|oauth|invalid[_ ]token|"
                     r"expired token)\b", re.I)
IST = timezone(timedelta(hours=5, minutes=30))


class ZohoMCPError(Exception):
    """kind: paused | limit | not_connected | no_claude | failed | blocked (nothing sent) | unknown (a send may have gone out)."""

    def __init__(self, kind: str, reason: str):
        super().__init__(reason)
        self.kind, self.reason = kind, reason


def claude_bin() -> str:
    for p in (os.environ.get("ZOHO_MCP_CLAUDE"), os.path.expanduser("~/.local/bin/claude"), "/opt/homebrew/bin/claude",
              "/usr/local/bin/claude", shutil.which("claude")):
        if p and os.path.isfile(p) and os.access(p, os.X_OK):
            return p
    raise ZohoMCPError("no_claude", "Claude Code isn't installed on this Mac (no claude command found).")


def server_config() -> dict:
    """The Zoho server entry from Claude Code's user config (~/.claude.json, or the config dir's .claude.json)."""
    cands = []
    cfg_dir = os.environ.get("ZOHO_MCP_CONFIG_DIR")
    if cfg_dir:
        cands.append(os.path.join(cfg_dir, ".claude.json"))
    cands.append(os.path.expanduser("~/.claude.json"))
    for p in cands:
        try:
            with open(p, encoding="utf-8") as f:
                srv = (json.load(f).get("mcpServers") or {}).get(SERVER)
        except (OSError, ValueError):
            continue
        if isinstance(srv, dict) and srv.get("url"):
            return srv
    raise ZohoMCPError("not_connected", "Claude Code has no '%s' MCP server. Add Zoho Mail's MCP server in Claude Code "
                                        "(claude mcp add) and sign in once." % SERVER)


def pause_reason() -> str | None:
    """The AI pause policy's answer for Claude Code runs: a reason when paused, else None (no policy = not paused)."""
    script = os.environ.get("AI_POLICY_SCRIPT")
    if not script or not os.path.isfile(script):
        return None
    try:
        r = subprocess.run(["/usr/bin/python3", script, "should-defer", "--scope", "claude_cli"], capture_output=True,
                           text=True, timeout=30, env={**os.environ, "ASC_INSIGHTS_HUB": "1"})
        d = json.loads(r.stdout or "{}")
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return None
    if d.get("defer") is True:
        until = d.get("until_epoch")
        when = datetime.fromtimestamp(int(until), IST).strftime("%d %b %H:%M IST") if until else "later"
        return "Claude is paused (session or weekly limit) until " + when
    return None


def run(prompt: str, tools: list[str], timeout: int = 180, settings: dict | None = None, max_turns: int = 4) -> list[dict]:
    """One headless Claude Code run. Returns every Zoho tool call: {name, input, text, is_error} (text = raw result)."""
    reason = pause_reason()
    if reason:
        raise ZohoMCPError("paused", reason)
    exe = claude_bin()
    srv = server_config()
    tmp = tempfile.mkdtemp(prefix="zoho-mcp-")
    os.chmod(tmp, 0o700)
    try:
        cfg = os.path.join(tmp, "mcp.json")
        fd = os.open(cfg, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w") as f:
            json.dump({"mcpServers": {SERVER: srv}}, f)
        cmd = [exe, "-p", "--model", MODEL, "--output-format", "stream-json", "--verbose", "--strict-mcp-config",
               "--mcp-config", cfg, "--setting-sources", "", "--tools", "", "--allowedTools",
               " ".join(PREFIX + t for t in tools), "--max-turns", str(max_turns),
               "--system-prompt", SYSTEM]
        if settings is not None:
            sp = os.path.join(tmp, "settings.json")
            with open(sp, "w") as f:
                json.dump(settings, f)
            cmd += ["--settings", sp]
        cmd.append(prompt)
        env = dict(os.environ)
        env.pop("CLAUDE_CONFIG_DIR", None)
        # A newsletter's HTML can pass Claude Code's default 25,000-token cap for one tool result, which then hands the
        # model a file pointer instead of the result; raise it for these runs (the result is read from the stream).
        env["MAX_MCP_OUTPUT_TOKENS"] = "120000"
        if os.environ.get("ZOHO_MCP_CONFIG_DIR"):
            env["CLAUDE_CONFIG_DIR"] = os.environ["ZOHO_MCP_CONFIG_DIR"]
        try:
            p = subprocess.run(cmd, cwd=tmp, env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True,
                               timeout=timeout)
        except subprocess.TimeoutExpired:
            raise ZohoMCPError("failed", "The Claude run for Zoho Mail took longer than %d s." % timeout)
        return parse_stream(p.stdout, p.stderr, p.returncode)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
        _forget_run(tmp)


def _projects_dirs() -> list[str]:
    roots = [os.environ.get("ZOHO_MCP_CONFIG_DIR") or os.path.expanduser("~/.claude")]
    return [os.path.join(r, "projects") for r in roots]


def _forget_run(tmp: str) -> None:
    """Claude Code keeps a project folder per working folder (large tool results land there even without a saved
    session). The run's folder is unique to it, named after its temporary working folder: remove it, so no mail text
    stays on disk."""
    tag = re.sub(r"[^A-Za-z0-9]", "-", os.path.basename(tmp.rstrip("/")))   # Claude Code's folder-name spelling
    for root in _projects_dirs():
        try:
            for name in os.listdir(root):
                if name.endswith("-" + tag) and tag.startswith(("zoho-mcp-", "zoho-send-")):
                    shutil.rmtree(os.path.join(root, name), ignore_errors=True)
        except OSError:
            pass


PERSISTED_RE = re.compile(r"<persisted-output>.*?saved to:\s*(\S+)", re.S)


def _full_text(text: str) -> str:
    """A large tool result arrives as a pointer to the file Claude Code saved it in: read that file instead."""
    m = PERSISTED_RE.match(text.strip())
    if not m:
        return text
    path = os.path.realpath(m.group(1))
    if not any(path.startswith(os.path.realpath(r) + os.sep) for r in _projects_dirs()):
        return text
    try:
        with open(path, encoding="utf-8") as f:
            raw = f.read()
    except OSError:
        return text
    try:   # saved either as the plain result or as a list of content blocks
        blocks = json.loads(raw)
        if isinstance(blocks, list):
            return "".join(b.get("text", "") for b in blocks if isinstance(b, dict))
    except ValueError:
        pass
    return raw


def parse_stream(stdout: str, stderr: str = "", code: int = 0) -> list[dict]:
    uses: dict[str, dict] = {}
    calls: list[dict] = []
    result: dict = {}
    connected = None
    for line in stdout.splitlines():
        try:
            e = json.loads(line)
        except ValueError:
            continue
        t = e.get("type")
        if t == "system" and e.get("subtype") == "init":
            for s in e.get("mcp_servers") or []:
                if s.get("name") == SERVER:
                    connected = s.get("status")
        elif t == "assistant":
            for c in (e.get("message") or {}).get("content") or []:
                if isinstance(c, dict) and c.get("type") == "tool_use":
                    uses[c.get("id")] = {"name": str(c.get("name", "")).replace(PREFIX, ""), "input": c.get("input") or {}}
        elif t == "user":
            for c in (e.get("message") or {}).get("content") or []:
                if isinstance(c, dict) and c.get("type") == "tool_result" and c.get("tool_use_id") in uses:
                    cc = c.get("content")
                    text = "".join(x.get("text", "") for x in cc if isinstance(x, dict)) if isinstance(cc, list) else str(cc or "")
                    text = _full_text(text)
                    calls.append({**uses[c["tool_use_id"]], "text": text, "is_error": bool(c.get("is_error"))})
        elif t == "result":
            result = e
    words = " ".join([str(result.get("result") or ""), " ".join(str(x) for x in result.get("errors") or []), stderr[-600:]])
    if connected is not None and connected != "connected":
        raise ZohoMCPError("not_connected", "Claude Code's Zoho Mail connection is '%s': open Claude Code, run /mcp and "
                                            "sign in to Zoho Mail again." % connected)
    if not calls:
        if LIMIT_RE.search(words):
            raise ZohoMCPError("limit", "Claude hit a usage limit: " + words.strip()[:160])
        if AUTH_RE.search(words):
            raise ZohoMCPError("not_connected", "Claude Code's Zoho Mail sign-in needs renewing (run /mcp in Claude Code).")
        raise ZohoMCPError("failed", "The Claude run made no Zoho call (exit %d): %s" % (code, words.strip()[:200] or "no output"))
    return calls


def payload(call: dict):
    """The Zoho API's data block from a raw tool result, or raises with Zoho's own error words."""
    try:
        d = json.loads(call["text"])
    except ValueError:
        if AUTH_RE.search(call["text"]):
            raise ZohoMCPError("not_connected", "Zoho Mail refused Claude Code's sign-in: run /mcp in Claude Code and sign in again.")
        raise ZohoMCPError("failed", "Zoho answered %s with: %s" % (call["name"], call["text"][:160]))
    inner = d.get("data") if isinstance(d, dict) else None
    status = (inner or {}).get("status") if isinstance(inner, dict) else None
    if call.get("is_error") or not isinstance(inner, dict) or (isinstance(status, dict) and status.get("code") not in (200, 201, None)):
        words = json.dumps(d)[:200]
        if AUTH_RE.search(words):
            raise ZohoMCPError("not_connected", "Zoho Mail refused Claude Code's sign-in: run /mcp in Claude Code and sign in again.")
        raise ZohoMCPError("failed", "Zoho answered %s with an error: %s" % (call["name"], words))
    return inner.get("data")


def _folder(fid: str, folders: dict) -> str:
    # By name, not type: Zoho's smart folders (Newsletter, Notification) have folderType "Inbox", and the ledger keeps
    # them apart from the Inbox the way Zoho's own list shows them.
    name, kind = folders.get(str(fid), ("", ""))
    if kind.lower() == "sent":
        return "SENT"
    if kind.lower() == "drafts":
        return "DRAFT"
    return (name or kind or "").upper()


def list_mails(limit: int = 60) -> list[dict]:
    """The newest `limit` messages of every folder (All messages, Sent included), newest first, unread kept unread."""
    limit = max(1, min(int(limit), 200))
    args_folders = {"path_variables": {"accountId": "me"}}
    args_list = {"path_variables": {"accountId": "me"},
                 "query_params": {"limit": limit, "includeSent": True, "fields": LIST_FIELDS}}
    calls = run("Call ZohoMail_list_folders with %s and ZohoMail_list_mails with %s."
                % (json.dumps(args_folders), json.dumps(args_list)), ["ZohoMail_list_folders", "ZohoMail_list_mails"])
    folders: dict[str, tuple[str, str]] = {}
    mails = None
    for c in calls:
        if c["name"] == "ZohoMail_list_folders":
            data = payload(c)
            for f in (data.get("folders") if isinstance(data, dict) else data) or []:
                folders[str(f.get("folderId"))] = (str(f.get("folderName") or ""), str(f.get("folderType") or ""))
        elif c["name"] == "ZohoMail_list_mails":
            data = payload(c)
            mails = data.get("messages") if isinstance(data, dict) else data
    if mails is None:
        raise ZohoMCPError("failed", "The Claude run didn't list the mail.")
    out = []
    for m in mails:
        mid = str(m.get("messageId") or "")
        if not re.fullmatch(r"\d{6,25}", mid):
            continue
        ms = int(m["receivedTime"]) if str(m.get("receivedTime") or "").isdigit() else None
        out.append({"id": mid, "from": html.unescape(str(m.get("fromAddress") or ""))[:200],
                    "subject": html.unescape(str(m.get("subject") or ""))[:300],
                    "folder": _folder(str(m.get("folderId") or ""), folders),
                    "time": datetime.fromtimestamp(ms / 1000, IST).strftime("%I:%M %p").lstrip("0") if ms else "",
                    "received_ms": ms, "unread": str(m.get("status")) == "0",
                    "thread_id": str(m.get("threadId") or "")})
    return out


def _header(h: dict, name: str) -> str:
    for k, v in h.items():
        if k.lower() == name.lower():
            return " ".join(v) if isinstance(v, list) else str(v)
    return ""


def texts(ids: list[str]) -> dict:
    """HTML body and reply headers of up to 10 messages (they stay unread). {id: {...}} or {id: {"error": ...}}."""
    ids = [i.lstrip("t") for i in ids if re.fullmatch(r"t?\d{6,25}", str(i))][:10]
    if not ids:
        return {}
    asks = []
    for i in ids:
        asks.append("ZohoMail_get_mail_html with %s" % json.dumps({"path_variables": {"accountId": "me", "messageId": i}}))
        asks.append("ZohoMail_get_mail_headers with %s" % json.dumps({"path_variables": {"accountId": "me", "messageId": i},
                                                                       "query_params": {"rawFormat": False}}))
    calls = run("Make these %d calls: %s." % (len(asks), "; ".join(asks)),
                ["ZohoMail_get_mail_html", "ZohoMail_get_mail_headers"], timeout=240)
    out: dict[str, dict] = {i: {} for i in ids}
    for c in calls:
        mid = str(((c.get("input") or {}).get("path_variables") or {}).get("messageId") or "")
        if mid not in out:
            continue
        try:
            data = payload(c)
        except ZohoMCPError as e:
            if e.kind == "not_connected":
                raise
            out[mid]["error"] = e.reason[:80]
            continue
        if c["name"] == "ZohoMail_get_mail_html":
            out[mid]["html"] = str((data or {}).get("htmlContent") or (data or {}).get("content") or "")[:60000]
        else:
            h = (data or {}).get("headerContent") or {}
            auth = _header(h, "Authentication-Results").lower()
            out[mid].update({"from": _header(h, "From"), "message_id": _header(h, "Message-Id"),
                             "in_reply_to": _header(h, "In-Reply-To"), "refs": _header(h, "References"),
                             "auth": "dmarc=pass" in auth or _header(h, "X-ZohoMail-DKIM").lower().startswith("pass")})
    for mid, v in out.items():
        if "html" not in v and "error" not in v:
            v["error"] = "not returned"
    return out


SEND_KEYS = ("fromAddress", "toAddress", "subject", "content", "contentType", "inReplyTo", "referencesHeader")


def _norm(s) -> str:
    return re.sub(r"[ \t]+\n", "\n", str(s or "").replace("\r\n", "\n")).strip()


def verify_send(expected_path: str) -> int:
    """PreToolUse hook: allow the send call only when its fields equal the approved mail, and only once a run."""
    try:
        event = json.load(sys.stdin)
        with open(expected_path, encoding="utf-8") as f:
            want = json.load(f)
    except (OSError, ValueError) as e:
        print("Send blocked: the check couldn't read the approved mail (%s)." % e, file=sys.stderr)
        return 2
    body = ((event.get("tool_input") or {}).get("body")) or {}
    marker = expected_path + ".sent"
    if os.path.exists(marker):
        print("Send blocked: this run already sent its one mail.", file=sys.stderr)
        return 2
    for k in SEND_KEYS:
        if _norm(body.get(k)) != _norm(want.get(k)):
            print("Send blocked: %s differs from the approved mail. Copy the arguments exactly." % k, file=sys.stderr)
            return 2
    extra = [k for k, v in body.items() if k not in SEND_KEYS and v not in (None, "", False, [])]
    if extra:
        print("Send blocked: unexpected fields %s. Send only the given fields." % ", ".join(sorted(extra)), file=sys.stderr)
        return 2
    open(marker, "w").close()
    return 0


def send(to: str, subject: str, body: str, from_addr: str, in_reply_to: str = "", references: str = "") -> dict:
    """Sends ONE plain-text mail exactly as approved. Returns Zoho's answer data (messageId etc.)."""
    if not re.fullmatch(r"[^@\s,;<>]+@[^@\s,;<>]+\.[^@\s,;<>]+", to.strip()):
        raise ZohoMCPError("failed", "The recipient isn't a single valid address.")
    if not re.fullmatch(r"[^@\s,;<>]+@[^@\s,;<>]+\.[^@\s,;<>]+", from_addr.strip()):
        raise ZohoMCPError("failed", "The sender address isn't valid.")
    want = {"fromAddress": from_addr.strip(), "toAddress": to.strip(), "subject": subject, "content": body,
            "contentType": "plaintext"}
    if in_reply_to:
        want["inReplyTo"] = in_reply_to
    if references:
        want["referencesHeader"] = references
    tmp = tempfile.mkdtemp(prefix="zoho-send-")
    os.chmod(tmp, 0o700)
    try:
        exp = os.path.join(tmp, "expected.json")
        with open(exp, "w", encoding="utf-8") as f:
            json.dump(want, f)
        hook = "/usr/bin/python3 %s verify-send %s" % (_q(os.path.abspath(__file__)), _q(exp))
        settings = {"hooks": {"PreToolUse": [{"matcher": PREFIX + "ZohoMail_send_mail",
                                               "hooks": [{"type": "command", "command": hook, "timeout": 30}]}]}}
        args = {"path_variables": {"accountId": "me"}, "body": want}
        try:
            calls = run("Call ZohoMail_send_mail once with exactly this JSON: %s" % json.dumps(args, ensure_ascii=False),
                        ["ZohoMail_send_mail"], settings=settings, max_turns=3)
        except ZohoMCPError as e:
            # The check let the send call through, so Zoho may have sent it even though the run then failed: never
            # report that as "not sent" (a fallback would send the mail twice).
            if os.path.exists(exp + ".sent"):
                raise ZohoMCPError("unknown", "The send call reached Zoho but its answer wasn't read (%s). Check Sent in "
                                              "Zoho before sending again." % e.reason[:100])
            raise
        sent = os.path.exists(exp + ".sent")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    ok = [c for c in calls if c["name"] == "ZohoMail_send_mail" and not c.get("is_error")]
    if sent and not ok:
        raise ZohoMCPError("unknown", "The send call reached Zoho but its answer was an error or missing: %s. Check Sent "
                                      "in Zoho before sending again." % ((calls[-1]["text"] if calls else "")[:120]))
    if not sent or not ok:
        why = (calls[-1]["text"] if calls else "")[:160]
        raise ZohoMCPError("blocked", "The mail was not sent: the check stopped a send call that didn't match the "
                                      "approved text. " + why)
    return payload(ok[-1]) or {}


def _q(s: str) -> str:
    return "'" + s.replace("'", "'\\''") + "'"


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("status")
    pl = sub.add_parser("list")
    pl.add_argument("--limit", type=int, default=60)
    pt = sub.add_parser("texts")
    pt.add_argument("ids", nargs="+")
    ps = sub.add_parser("send")
    ps.add_argument("--to", required=True)
    ps.add_argument("--subject", required=True)
    ps.add_argument("--body-file", required=True)
    ps.add_argument("--from", dest="from_addr", required=True)
    ps.add_argument("--in-reply-to", default="")
    ps.add_argument("--references", default="")
    pv = sub.add_parser("verify-send")
    pv.add_argument("expected")
    a = ap.parse_args(argv)
    if a.cmd == "verify-send":
        return verify_send(a.expected)
    try:
        if a.cmd == "status":
            reason = pause_reason()
            if reason:
                raise ZohoMCPError("paused", reason)
            claude_bin()
            server_config()
            out = {"ok": True}
        elif a.cmd == "list":
            out = {"ok": True, "messages": list_mails(a.limit)}
        elif a.cmd == "texts":
            out = {"ok": True, "texts": texts(a.ids)}
        else:
            with open(a.body_file, encoding="utf-8") as f:
                body = f.read()
            data = send(a.to, a.subject, body, a.from_addr, a.in_reply_to, a.references)
            out = {"ok": True, "message_id": str(data.get("messageId") or "")}
    except ZohoMCPError as e:
        print(json.dumps({"ok": False, "kind": e.kind, "reason": e.reason}))
        return 3
    print(json.dumps(out, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
