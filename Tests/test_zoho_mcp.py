"""Tests for the bundled Zoho Mail MCP bridge (Sources/HmunmawiApp/Resources/zoho_mcp.py). No Claude run, no network."""
from __future__ import annotations

import io
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "Sources" / "HmunmawiApp" / "Resources"))
import zoho_mcp as z  # noqa: E402

P = z.PREFIX


def stream(*events) -> str:
    return "\n".join(json.dumps(e) for e in events)


def init(status="connected"):
    return {"type": "system", "subtype": "init", "mcp_servers": [{"name": z.SERVER, "status": status}]}


def use(i, name, inp):
    return {"type": "assistant", "message": {"content": [{"type": "tool_use", "id": i, "name": P + name, "input": inp}]}}


def result(i, text, err=False):
    return {"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": i, "is_error": err,
                                                      "content": [{"type": "text", "text": text}]}]}}


def zoho(data):
    return json.dumps({"data": {"status": {"code": 200, "description": "OK"}, "data": data}, "status": "success"})


class StreamTests(unittest.TestCase):
    def test_raw_tool_results_are_returned_not_the_models_words(self):
        out = stream(init(), use("a", "ZohoMail_list_mails", {"x": 1}), result("a", zoho({"messages": []})),
                     {"type": "result", "result": "DONE (the model may say anything here)"})
        calls = z.parse_stream(out)
        self.assertEqual(calls[0]["name"], "ZohoMail_list_mails")
        self.assertEqual(z.payload(calls[0]), {"messages": []})

    def test_usage_limit_is_its_own_kind(self):
        out = stream(init(), {"type": "result", "is_error": True, "result": "You've hit your session limit · resets 3pm"})
        with self.assertRaises(z.ZohoMCPError) as e:
            z.parse_stream(out)
        self.assertEqual(e.exception.kind, "limit")

    def test_signed_out_connection_is_not_connected(self):
        with self.assertRaises(z.ZohoMCPError) as e:
            z.parse_stream(stream(init("needs-auth"), {"type": "result", "result": "DONE"}))
        self.assertEqual(e.exception.kind, "not_connected")

    def test_zoho_error_status_raises(self):
        call = {"name": "ZohoMail_list_mails", "text": json.dumps({"data": {"status": {"code": 500}, "data": {}}}), "is_error": False}
        with self.assertRaises(z.ZohoMCPError):
            z.payload(call)


class FolderTests(unittest.TestCase):
    def test_smart_folders_keep_their_names(self):
        folders = {"1": ("Inbox", "Inbox"), "2": ("Newsletter", "Inbox"), "3": ("Notification", "Inbox"), "4": ("Sent", "Sent"),
                   "5": ("Drafts", "Drafts")}
        self.assertEqual([z._folder(i, folders) for i in "12345"], ["INBOX", "NEWSLETTER", "NOTIFICATION", "SENT", "DRAFT"])
        self.assertEqual(z._folder("9", folders), "")

    def test_list_maps_to_ledger_shape(self):
        calls = [{"name": "ZohoMail_list_folders", "input": {}, "is_error": False,
                  "text": zoho({"folders": [{"folderId": "7", "folderName": "Newsletter", "folderType": "Inbox"}]})},
                 {"name": "ZohoMail_list_mails", "input": {}, "is_error": False,
                  "text": zoho({"messages": [{"messageId": "1796337914144125400", "folderId": "7", "fromAddress": "a@b.co",
                                              "subject": "Hi &amp; bye", "receivedTime": "1796337914127", "status": "0"},
                                             {"messageId": "not-a-number", "folderId": "7"}]})}]
        with mock.patch.object(z, "run", return_value=calls):
            rows = z.list_mails(60)
        self.assertEqual(len(rows), 1)
        r = rows[0]
        self.assertEqual((r["id"], r["folder"], r["subject"], r["unread"], r["received_ms"]),
                         ("1796337914144125400", "NEWSLETTER", "Hi & bye", True, 1796337914127))
        self.assertRegex(r["time"], r"^\d{1,2}:\d\d [AP]M$")


class SendCheckTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.exp = os.path.join(self.tmp.name, "expected.json")
        with open(self.exp, "w") as f:
            json.dump({"fromAddress": "a@b.co", "toAddress": "c@d.co", "subject": "Hi", "content": "One\nTwo",
                       "contentType": "plaintext"}, f)

    def tearDown(self):
        self.tmp.cleanup()

    def check(self, body) -> int:
        with mock.patch.object(sys, "stdin", io.StringIO(json.dumps({"tool_input": {"body": body}}))), \
                mock.patch.object(sys, "stderr", io.StringIO()):
            return z.verify_send(self.exp)

    def good(self, **kw):
        b = {"fromAddress": "a@b.co", "toAddress": "c@d.co", "subject": "Hi", "content": "One\r\nTwo", "contentType": "plaintext"}
        b.update(kw)
        return b

    def test_exact_mail_passes_once(self):
        self.assertEqual(self.check(self.good()), 0)
        self.assertEqual(self.check(self.good()), 2)   # one send per run

    def test_changed_text_recipient_or_extra_field_is_blocked(self):
        self.assertEqual(self.check(self.good(content="One\nTwo!")), 2)
        self.assertEqual(self.check(self.good(toAddress="x@d.co")), 2)
        self.assertEqual(self.check(self.good(bccAddress="spy@x.co")), 2)
        self.assertFalse(os.path.exists(self.exp + ".sent"))

    def test_send_rejects_bad_addresses_before_any_run(self):
        with mock.patch.object(z, "run") as run:
            with self.assertRaises(z.ZohoMCPError):
                z.send("a@b.co, c@d.co", "s", "b", "me@x.co")
            run.assert_not_called()

    def test_failed_run_after_allowed_send_is_unknown_not_retryable(self):
        def fake_run(prompt, tools, timeout=180, settings=None, max_turns=4):
            cmd = settings["hooks"]["PreToolUse"][0]["hooks"][0]["command"]
            exp = cmd.rsplit(" ", 1)[1].strip("'")
            open(exp + ".sent", "w").close()                 # the check let the call through…
            raise z.ZohoMCPError("failed", "timed out")      # …then the run failed
        with mock.patch.object(z, "run", side_effect=fake_run):
            with self.assertRaises(z.ZohoMCPError) as e:
                z.send("c@d.co", "Hi", "One", "a@b.co")
        self.assertEqual(e.exception.kind, "unknown")


class PauseTests(unittest.TestCase):
    def test_paused_policy_stops_before_claude(self):
        with tempfile.TemporaryDirectory() as d:
            fake = os.path.join(d, "policy.py")
            with open(fake, "w") as f:
                f.write("import json\nprint(json.dumps({'defer': True, 'until_epoch': 1796400000}))\n")
            with mock.patch.dict(os.environ, {"AI_POLICY_SCRIPT": fake}), mock.patch.object(z, "claude_bin") as cb:
                with self.assertRaises(z.ZohoMCPError) as e:
                    z.run("x", ["ZohoMail_list_mails"])
                cb.assert_not_called()
        self.assertEqual(e.exception.kind, "paused")


if __name__ == "__main__":
    unittest.main()
