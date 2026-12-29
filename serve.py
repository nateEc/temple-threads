#!/usr/bin/env python3
"""Serve a read-only view of selected local Codex session logs."""
from contextlib import closing
from datetime import datetime, timezone
from html import escape
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import sqlite3

from urllib.parse import unquote, urlsplit
from uuid import UUID

IDENTITY = {"service": "temple-threads", "version": "1.3.1"}
CODEX = Path.home() / ".codex"
HTML = Path(__file__).with_name("index.html")
TRACKED = Path.home() / "Library/Application Support/Temple Threads/tracked.json"
HISTORY = (CODEX / "thread_history_1.sqlite").as_uri() + "?mode=ro"


def appearance():
    """Expose only resolved appearance values, never arbitrary local settings."""
    try:
        with TRACKED.with_name("appearance.json").open("rb") as source:
            data = source.read(4097)
        if len(data) > 4096:
            return None
        values = json.loads(data)
        if not isinstance(values, dict) or type(values["dark"]) is not bool:
            return None
        result = {"dark": values["dark"]}
        for key in ("surface", "ink", "accent"):
            value = values[key]
            if not isinstance(value, str) or not re.fullmatch(r"#[0-9a-fA-F]{6}", value):
                return None
            result[key] = value
        for key in ("uiFont", "codeFont"):
            value = values[key]
            if (not isinstance(value, str) or len(value) > 128 or not value.isprintable()
                    or any(c in value for c in '";{}<>\\')):
                return None
            result[key] = value
        for key, minimum, maximum in (("uiSize", 11, 16), ("codeSize", 8, 24)):
            value = values[key]
            if type(value) not in (int, float) or not minimum <= value <= maximum:
                return None
            result[key] = value
        return result
    except (OSError, ValueError, KeyError, RecursionError):
        return None


def tracked_sessions():
    entries = json.loads(TRACKED.read_text())
    if isinstance(entries, dict):
        if entries.get("version") not in (2, 3) or not isinstance(entries.get("rules"), dict):
            raise ValueError("Invalid watch list")
        entries = entries.get("chats")
    if not isinstance(entries, list):
        raise ValueError("Invalid watch list")
    seen = set()
    for entry in entries:
        if not isinstance(entry, dict) or not all(
            isinstance(entry.get(field), str) for field in ("id", "title", "parent", "group")
        ):
            raise ValueError("Invalid session")
        for field in ("id", "parent"):
            if str(UUID(entry[field])) != entry[field]:
                raise ValueError("Invalid thread ID")
        if entry["id"] not in seen:
            yield entry
            seen.add(entry["id"])


def session(db, entry, has_completed_at):
    thread_id = entry["id"]
    row = db.execute(
        "SELECT turn_id, status, started_at FROM thread_turns "
        "WHERE thread_id=? ORDER BY rollout_ordinal DESC LIMIT 1", (thread_id,)
    ).fetchone()
    state = "unknown"
    if row:
        if row["status"] == "inProgress":
            state = "running"
        elif row["status"] in ("completed", "interrupted", "failed"):
            state = "idle"
    # A short turn can finish between polls or be followed immediately by a new turn.
    completed = "completed_at" if has_completed_at else "NULL"
    last = db.execute(
        "SELECT turn_id AS id, status, duration_ms AS duration, started_at AS started, "
        f"{completed} AS completed FROM thread_turns "
        "WHERE thread_id=? AND status IN ('completed','interrupted','failed') "
        "ORDER BY rollout_ordinal DESC LIMIT 1", (thread_id,)
    ).fetchone()
    result = {
        "id": thread_id, "title": entry["title"], "state": state,
        "parent": entry["parent"], "group": entry["group"],
        "started": row["started_at"] if row else None,
        "last": dict(last) if last else None,
    }
    # Only a proven absence of history is safe to use as an empty baseline.
    if row is None:
        result["empty"] = True
    return result


def snapshot():
    chats = list(tracked_sessions())
    threads = []
    if chats:
        with closing(sqlite3.connect(HISTORY, uri=True, timeout=1)) as db:
            db.row_factory = sqlite3.Row
            db.execute("BEGIN")
            columns = {col["name"] for col in db.execute("PRAGMA table_info(thread_turns)")}
            threads = [session(db, entry, "completed_at" in columns) for entry in chats]
    return {**IDENTITY, "checked": datetime.now(timezone.utc).isoformat(), "threads": threads,
            "appearance": appearance()}


def history_error(error):
    # The system Python on older Macs lacks sqlite_errorcode. Keep exception
    # messages local and only send fixed, actionable codes to clients.
    reason = str(error).lower()
    if "locked" in reason or "busy" in reason:
        return "history_busy"
    if "no such table" in reason or "no such column" in reason:
        return "history_schema"
    try:
        Path(unquote(urlsplit(HISTORY).path)).stat()
    except FileNotFoundError:
        return "history_missing"
    except OSError:
        pass
    return "history_unavailable"


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.headers.get("Host") != "127.0.0.1:8764":
            self.send_error(403)
            return
        status = 200
        mime = "application/json"
        if self.path == "/":
            # Apply the same palette on the first paint and subsequent status polls.
            initial = escape(json.dumps(appearance())).encode()
            data = HTML.read_bytes().replace(b'data-appearance=""', b'data-appearance="' + initial + b'"', 1)
            mime = "text/html"
        elif self.path == "/health":
            data = json.dumps(dict(IDENTITY, pid=os.getpid())).encode()
        elif self.path == "/status":
            try:
                data = json.dumps(snapshot(), ensure_ascii=False).encode()
            except (sqlite3.Error, OSError, ValueError, RecursionError) as error:
                code = history_error(error) if isinstance(error, sqlite3.Error) else "watch_list"
                data = json.dumps(dict(IDENTITY, error=code)).encode()
                status = 503
        else:
            self.send_error(404)
            return
        self.send_response(status)
        self.send_header("Content-Type", mime + "; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *_):
        pass


if __name__ == "__main__":
    with ThreadingHTTPServer(("127.0.0.1", 8764), Handler) as server:
        server.serve_forever()
