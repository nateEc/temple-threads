"""Exercise the dashboard without a Codex installation or a listening socket."""

from html.parser import HTMLParser
from io import BytesIO
import json
import os
from pathlib import Path
import sqlite3
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock, patch
from uuid import uuid4

import serve


class DashboardTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        history = self.history = root / "history.sqlite"
        self.catalog = root / "state.sqlite"
        paths = patch.multiple(serve, TRACKED=root / "tracked.json", CATALOG=self.catalog,
                               HISTORY=history.as_uri() + "?mode=ro")
        paths.start()
        self.addCleanup(paths.stop)
        self.chat = dict(id=str(uuid4()), title="Fix search", parent=str(uuid4()), group="Editor")
        serve.TRACKED.write_text(json.dumps([self.chat]))
        self.db = sqlite3.connect(history)
        self.addCleanup(self.db.close)
        self.db.execute("""CREATE TABLE thread_turns (
            thread_id TEXT, rollout_ordinal INTEGER, turn_id TEXT,
            status TEXT, started_at INTEGER, duration_ms INTEGER
        )""")

    def turn(self, ordinal, status, duration=None):
        self.db.execute("INSERT INTO thread_turns VALUES (?, ?, ?, ?, ?, ?)",
                        (self.chat["id"], ordinal, f"turn-{ordinal}", status, 100 + ordinal, duration))
        self.db.commit()

    def route(self, history_id, public_id=None):
        public = public_id or self.chat["id"]
        path = f"/private/rollout-2026-01-01T01-02-03-{public}_{history_id}.jsonl"
        with sqlite3.connect(self.catalog) as db:
            db.execute("CREATE TABLE IF NOT EXISTS threads (id TEXT PRIMARY KEY, rollout_path TEXT)")
            db.execute("INSERT OR REPLACE INTO threads VALUES (?,?)", (self.chat["id"], path))

    def test_live_history_after_rollout_change_keeps_original_link(self):
        self.turn(500, "completed", 150)
        storage = str(uuid4())
        self.route(storage)
        self.db.executemany("INSERT INTO thread_turns VALUES (?, ?, ?, ?, ?, ?)", [
            (storage, 1, "new-result", "completed", 650, 2000),
            (storage, 2, "live", "inProgress", 670, None),
        ])
        self.db.commit()
        data = json.loads(self.request().wfile.getvalue())
        row, = data["threads"]
        self.assertEqual((row["state"], row["started"]), ("running", 670))
        self.assertEqual(row["id"], self.chat["id"])
        self.assertEqual(row["last"]["id"], "new-result")
        self.assertEqual(row["previousHistoryTurnID"], "turn-500")
        self.assertNotIn(storage, json.dumps(data))
        self.assertNotIn("rollout-", json.dumps(data))
        self.db.execute("UPDATE thread_turns SET status='completed', duration_ms=1300 WHERE turn_id='live'")
        self.db.commit()
        done, = serve.snapshot()["threads"]
        self.assertEqual((done["id"], done["state"], done["last"]["id"]),
                         (self.chat["id"], "idle", "live"))
        self.assertEqual(done["last"]["duration"], 1300)
        self.assertEqual(serve.snapshot()["threads"], [done])

    def test_current_rollout_is_authoritative_and_can_change_again(self):
        self.turn(5, "inProgress")
        storage = str(uuid4())
        self.route(storage)
        # Until the first row exists in the new history, the abandoned run is not live.
        pending, = serve.snapshot()["threads"]
        self.assertEqual(pending["state"], "unknown")
        self.assertNotIn("empty", pending)
        self.db.execute("INSERT INTO thread_turns VALUES (?,1,'next','inProgress',200,NULL)", (storage,))
        self.db.commit()
        running, = serve.snapshot()["threads"]
        self.assertEqual((running["state"], running["started"], running["last"]), ("running", 200, None))
        other = str(uuid4())
        self.route(other)
        self.db.execute("INSERT INTO thread_turns VALUES (?,1,'final','interrupted',220,900)", (other,))
        self.db.commit()
        stopped, = serve.snapshot()["threads"]
        self.assertEqual((stopped["state"], stopped["last"]["id"]), ("idle", "final"))

    def test_only_an_exact_rollout_for_the_watched_chat_can_redirect_history(self):
        self.turn(1, "completed")
        other = str(uuid4())
        self.db.execute("INSERT INTO thread_turns VALUES (?,1,'foreign','inProgress',201,NULL)", (other,))
        self.db.commit()
        for storage, public in [(other, str(uuid4())), ("bad", None), (other + ".jsonl.extra", None)]:
            self.route(storage, public)
            row, = serve.snapshot()["threads"]
            self.assertEqual((row["state"], row["last"]["id"]), ("idle", "turn-1"))
            self.assertNotIn("previousHistoryTurnID", row)

    def test_busy_catalog_does_not_replay_the_prior_result(self):
        self.turn(5, "completed")
        storage = str(uuid4())
        self.route(storage)
        self.db.execute("INSERT INTO thread_turns VALUES (?,1,'current','inProgress',200,NULL)", (storage,))
        self.db.commit()
        with sqlite3.connect(self.catalog) as db:
            db.execute("BEGIN EXCLUSIVE")
            self.assert_status_error("history_busy")
        self.assertEqual(serve.snapshot()["threads"][0]["state"], "running")

    def test_watch_list_preserves_order_and_first_occurrence(self):
        other = dict(self.chat, id=str(uuid4()), title="Edit docs")
        duplicate = dict(self.chat, title="Duplicate")
        serve.TRACKED.write_text(json.dumps([self.chat, other, duplicate]))
        self.assertEqual(list(serve.tracked_sessions()), [self.chat, other])
        serve.TRACKED.write_text("[]")
        self.assertEqual(serve.snapshot()["threads"], [])

    def test_invalid_watch_lists_are_rejected(self):
        for bad in ({}, dict(version=4, chats=[], rules={}), dict(version=2, chats=[], rules=None),
                    dict(version=2, chats={}), [None], [{}], [dict(self.chat, title=None)],
                    [dict(self.chat, id="invalid")], [dict(self.chat, parent="invalid")]):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                serve.TRACKED.write_text(json.dumps(bad))
                list(serve.tracked_sessions())

    def test_versioned_watch_list_shares_only_the_resolved_chats(self):
        watch_list = dict(version=2, chats=[dict(self.chat, addedAt=7)],
                          rules={self.chat["parent"]: {"mode": "private-rule"}})
        serve.TRACKED.write_text(json.dumps(watch_list))
        data = json.loads(self.request().wfile.getvalue())
        self.assertEqual(data["threads"], [dict(self.chat, state="unknown", empty=True,
                                                started=None, last=None)])
        self.assertNotIn("rules", data)
        self.assertNotIn("private-rule", json.dumps(data))
        watch_list.update(version=3, newThreadsSince=120)
        serve.TRACKED.write_text(json.dumps(watch_list))
        migrated = json.loads(self.request().wfile.getvalue())
        self.assertEqual(migrated["threads"], data["threads"])
        self.assertNotIn("newThreadsSince", migrated)
        self.assertNotIn("rules", migrated)

    def test_nested_chat_status_preserves_order_and_only_public_ancestor_fields(self):
        root = dict(id=self.chat["parent"], title=self.chat["group"])
        parent = dict(id=self.chat["id"], title=self.chat["title"])
        context = dict(id=str(uuid4()), title="Unwatched side chat")
        child = dict(id=str(uuid4()), title="Fix search", parent=context["id"], group=context["title"],
                     ancestors=[root, dict(parent, private="omit"), context])
        path = serve.TRACKED.with_name("unread.json")
        path.write_text(json.dumps([child["id"], context["id"], "untracked"]))
        serve.TRACKED.write_text(json.dumps(dict(version=3, rules={}, chats=[child, self.chat])))
        self.turn(1, "inProgress")
        self.db.execute("INSERT INTO thread_turns VALUES (?,1,'nested','completed',200,600)", (child["id"],))
        self.db.commit()
        data = json.loads(self.request().wfile.getvalue())
        nested, direct = data["threads"]
        self.assertEqual(nested["ancestors"], [root, parent, context])
        self.assertEqual((nested["id"], nested["state"], nested["unread"]), (child["id"], "idle", True))
        self.assertEqual((direct["id"], direct["state"]), (self.chat["id"], "running"))
        self.assertNotIn("unread", direct)
        self.assertNotIn("ancestors", direct)
        self.assertNotIn("untracked", json.dumps(data))
        for invalid in ("[]", "{", "{}", "[{}]", "null"):
            with self.subTest(unread=invalid):
                path.write_text(invalid)
                self.assertNotIn("unread", serve.snapshot()["threads"][0])

    def test_malformed_ancestor_paths_do_not_become_links(self):
        parent = dict(id=self.chat["parent"], title=self.chat["group"])
        for ancestors in ([], {}, [None], [dict(parent, id=12)], [dict(parent, title=None)],
                          [dict(parent, id="bad"), parent], [dict(parent, id=str(uuid4()))],
                          [parent, parent], [dict(parent, id=self.chat["id"]), parent]):
            with self.subTest(ancestors=ancestors):
                serve.TRACKED.write_text(json.dumps([dict(self.chat, ancestors=ancestors)]))
                self.assert_status_error("watch_list")

    def test_empty_history_is_distinct_from_an_unrecognized_status(self):
        self.assertEqual(serve.snapshot()["threads"], [
            dict(self.chat, state="unknown", empty=True, started=None, last=None)
        ])
        self.turn(1, "unrecognized")
        row = serve.snapshot()["threads"][0]
        self.assertEqual(row["state"], "unknown")
        self.assertNotIn("empty", row)

    def test_terminal_states_are_idle_and_keep_the_outcome(self):
        for ordinal, status in enumerate(("completed", "interrupted", "failed")):
            with self.subTest(status=status):
                self.turn(ordinal, status, 450)
                row = serve.snapshot()["threads"][0]
                self.assertEqual(row["state"], "idle")
                self.assertEqual(row["last"], dict(id=f"turn-{ordinal}", status=status, duration=450,
                                                    started=100 + ordinal, completed=None))

    def test_short_completion_survives_a_new_turn_between_polls(self):
        self.turn(1, "completed", 900)
        self.assertEqual(serve.snapshot()["threads"][0]["last"]["id"], "turn-1")
        self.turn(2, "completed", 70)
        self.turn(3, "inProgress")
        self.db.execute("ALTER TABLE thread_turns ADD COLUMN completed_at INTEGER")
        self.db.execute("UPDATE thread_turns SET completed_at=103 WHERE rollout_ordinal=2")
        self.db.commit()
        row = serve.snapshot()["threads"][0]
        self.assertEqual(row["state"], "running")
        self.assertEqual(row["started"], 103)
        self.assertEqual(row["last"], dict(id="turn-2", status="completed", duration=70,
                                           started=102, completed=103))

    def request(self, host="127.0.0.1:8764", path="/status"):
        handler = Mock(headers={"Host": host}, path=path, wfile=BytesIO())
        serve.Handler.do_GET(handler)
        return handler

    def test_only_expected_host_and_routes_can_serve_status(self):
        for host in (None, "example.org:8764", "127.0.0.1:8000"):
            with self.subTest(host=host):
                self.request(host).send_error.assert_called_once_with(403)
        self.request(path="/tracked.json").send_error.assert_called_once_with(404)
        response = self.request()
        response.send_response.assert_called_once_with(200)
        response.send_header.assert_any_call("Cache-Control", "no-store")
        data = json.loads(response.wfile.getvalue())
        self.assertEqual(data["threads"][0]["id"], self.chat["id"])
        self.assertEqual((data["service"], data["version"]), ("temple-threads", "1.4.2"))

    def test_health_identifies_the_running_server_without_data_files(self):
        serve.TRACKED.unlink()
        self.history.unlink()
        self.request(host="other", path="/health").send_error.assert_called_once_with(403)
        response = self.request(path="/health")
        response.send_response.assert_called_once_with(200)
        self.assertEqual(json.loads(response.wfile.getvalue()),
                         dict(service="temple-threads", version="1.4.2", pid=os.getpid()))

    def assert_status_error(self, code):
        response = self.request()
        response.send_response.assert_called_once_with(503)
        response.send_header.assert_any_call("Cache-Control", "no-store")
        self.assertEqual(json.loads(response.wfile.getvalue()),
                         dict(service="temple-threads", version="1.4.2", error=code))

    def test_broken_watch_list_returns_a_specific_error(self):
        serve.TRACKED.write_text("{")
        self.assert_status_error("watch_list")
        serve.TRACKED.unlink()
        self.assert_status_error("watch_list")

    def test_missing_history_matters_only_if_watching_chats(self):
        self.history.unlink()
        self.assert_status_error("history_missing")
        self.assertFalse(self.history.exists())
        serve.TRACKED.write_text("[]")
        self.assertEqual(json.loads(self.request().wfile.getvalue())["threads"], [])

    def test_history_schema_and_busy_are_distinct_and_recover(self):
        self.db.execute("BEGIN EXCLUSIVE")
        self.assert_status_error("history_busy")
        self.db.rollback()
        self.request().send_response.assert_called_once_with(200)
        self.db.execute("DROP TABLE thread_turns")
        self.assert_status_error("history_schema")

    def test_history_failure_does_not_expose_internal_details(self):
        with patch.object(serve.sqlite3, "connect", side_effect=sqlite3.Error("/private/unknown")):
            self.assert_status_error("history_unavailable")

    def test_initial_page_and_polls_share_only_resolved_appearance_fields(self):
        theme = dict(dark=False, surface="#FFFFFF", ink="#1f2328", accent="#0969da",
                     uiFont="A & B 中文", codeFont="JetBrains Mono", uiSize=16, codeSize=24)
        config = serve.TRACKED.with_name("appearance.json")
        config.write_text(json.dumps(dict(theme, privateKey="do not publish")))
        body = self.request(path="/").wfile.getvalue().decode()
        self.assertNotIn("do not publish", body)
        parser = HTMLParser()
        initial = {}
        parser.handle_starttag = lambda tag, attrs: initial.update(attrs) if tag == "html" else None
        parser.feed(body)
        self.assertEqual(json.loads(initial["data-appearance"]), theme)
        self.assertEqual(json.loads(self.request().wfile.getvalue())["appearance"], theme)
        theme.update(dark=True, uiFont="", codeFont="", uiSize=11, codeSize=8)
        config.write_text(json.dumps(theme))
        self.assertEqual(json.loads(self.request().wfile.getvalue())["appearance"], theme)

    def test_broken_or_missing_appearance_does_not_interrupt_monitoring(self):
        self.turn(1, "inProgress")
        theme = dict(dark=True, surface="#063121", ink="#c7e6da", accent="#e4f222",
                     uiFont="", codeFont="", uiSize=14, codeSize=12)
        bad = [None, b"{", b"[]", b"\xff", b"[" * 5000]
        for key, value in (("uiSize", 17), ("codeSize", 7), ("dark", 1), ("accent", "#gg4500"),
                           ("uiFont", 'Bad"; background:url(example.org)'), ("codeFont", "A\nB")):
            bad.append(json.dumps(dict(theme, **{key: value})).encode())
        for data in bad:
            with self.subTest(data=str(data)[:40]):
                if data is not None:
                    serve.TRACKED.with_name("appearance.json").write_bytes(data)
                payload = json.loads(self.request().wfile.getvalue())
                self.assertIsNone(payload["appearance"])
                self.assertEqual(payload["threads"][0]["state"], "running")

    def test_text_zoom_preserves_the_base_font_sizes(self):
        config = serve.TRACKED.with_name("appearance.json")
        theme = dict(dark=True, surface="#063121", ink="#c7e6da", accent="#e4f222",
                     uiFont="", codeFont="", uiSize=16, codeSize=13)
        for zoom in (80, 100, 110, 130):
            config.write_text(json.dumps(dict(theme, textZoom=zoom)))
            self.assertEqual(json.loads(self.request().wfile.getvalue())["appearance"],
                             dict(theme, textZoom=zoom))
        for invalid in (0, True, 140, "100%"):
            config.write_text(json.dumps(dict(theme, textZoom=invalid)))
            self.assertEqual(serve.appearance(), theme)
