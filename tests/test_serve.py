"""Exercise the dashboard without a Codex installation or a listening socket."""

from io import BytesIO
import json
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
        history = root / "history.sqlite"
        paths = patch.multiple(serve, TRACKED=root / "tracked.json",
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

    def test_watch_list_preserves_order_and_first_occurrence(self):
        other = dict(self.chat, id=str(uuid4()), title="Edit docs")
        duplicate = dict(self.chat, title="Duplicate")
        serve.TRACKED.write_text(json.dumps([self.chat, other, duplicate]))
        self.assertEqual(list(serve.tracked_sessions()), [self.chat, other])
        serve.TRACKED.write_text("[]")
        self.assertEqual(serve.snapshot()["threads"], [])

    def test_invalid_watch_lists_are_rejected(self):
        for bad in ({}, [None], [{}], [dict(self.chat, title=None)],
                    [dict(self.chat, id="invalid")], [dict(self.chat, parent="invalid")]):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                serve.TRACKED.write_text(json.dumps(bad))
                list(serve.tracked_sessions())

    def test_no_history_and_unrecognized_status_are_unknown(self):
        self.assertEqual(serve.snapshot()["threads"], [
            dict(self.chat, state="unknown", started=None, last=None)
        ])
        self.turn(1, "unrecognized")
        self.assertEqual(serve.snapshot()["threads"][0]["state"], "unknown")

    def test_terminal_states_are_idle_and_keep_the_outcome(self):
        for ordinal, status in enumerate(("completed", "interrupted", "failed")):
            with self.subTest(status=status):
                self.turn(ordinal, status, 450)
                row = serve.snapshot()["threads"][0]
                self.assertEqual(row["state"], "idle")
                self.assertEqual(row["last"], dict(id=f"turn-{ordinal}", status=status, duration=450))

    def test_short_completion_survives_a_new_turn_between_polls(self):
        self.turn(1, "completed", 900)
        self.assertEqual(serve.snapshot()["threads"][0]["last"]["id"], "turn-1")
        self.turn(2, "completed", 70)
        self.turn(3, "inProgress")
        row = serve.snapshot()["threads"][0]
        self.assertEqual(row["state"], "running")
        self.assertEqual(row["started"], 103)
        self.assertEqual(row["last"], dict(id="turn-2", status="completed", duration=70))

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
        self.assertEqual(json.loads(response.wfile.getvalue())["threads"][0]["id"], self.chat["id"])

    def test_broken_watch_list_returns_service_unavailable(self):
        serve.TRACKED.write_text("{")
        self.request().send_error.assert_called_once_with(503)
