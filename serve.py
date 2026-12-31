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

IDENTITY = {"service": "temple-threads", "version": "1.4.2"}
CODEX = Path.home() / ".codex"
CATALOG = CODEX / "state_5.sqlite"
HTML = Path(__file__).with_name("index.html")
TRACKED = Path.home() / "Library/Application Support/Temple Threads/tracked.json"
HISTORY = (CODEX / "thread_history_1.sqlite").as_uri() + "?mode=ro"
ROLLOUT_HISTORY = re.compile(
    r"rollout-\d{4}-\d\d-\d\dT\d\d-\d\d-\d\d-([0-9a-f-]{36})_"
    r"([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})\.jsonl(?:\.zst)?",
    re.IGNORECASE,
)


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
        zoom = values.get("textZoom")
        if type(zoom) is int and zoom in range(80, 131, 10):
            result["textZoom"] = zoom
        return result
    except (OSError, ValueError, KeyError, RecursionError):
        return None


def unread_ids():
    """Unread dots are optional. Never serve the list itself or block the status poll."""
    try:
        ids = json.loads(TRACKED.with_name("unread.json").read_text())
        if isinstance(ids, list) and all(isinstance(item, str) for item in ids):
            return set(ids)
    except (OSError, ValueError, RecursionError):
        pass
    return set()


def public_path(entry):
    refs = entry["ancestors"]
    if not isinstance(refs, list) or not refs:
        raise ValueError("Invalid ancestors")
    path = []
    visited = {entry["id"]}
    for ref in refs:
        if (not isinstance(ref, dict) or not isinstance(ref.get("id"), str)
                or not isinstance(ref.get("title"), str) or ref["id"] in visited
                or str(UUID(ref["id"])) != ref["id"]):
            raise ValueError("Invalid ancestor")
        visited.add(ref["id"])
        path.append({"id": ref["id"], "title": ref["title"]})
    if path[-1]["id"] != entry["parent"]:
        raise ValueError("Inconsistent parent")
    return path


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
        if entry.get("ancestors") is not None:
            entry["ancestors"] = public_path(entry)
        if entry["id"] not in seen:
            yield entry
            seen.add(entry["id"])


def history_routes(chats):
    """A new rollout can keep the public thread ID but use a separate history ID."""
    if not CATALOG.exists():
        return {}
    routes = {}
    # Only examine the current catalog paths. Never open or scan the rollout logs.
    with closing(sqlite3.connect(CATALOG.as_uri() + "?mode=ro", uri=True, timeout=0.6)) as db:
        db.execute("BEGIN")
        columns = {row[1] for row in db.execute("PRAGMA table_info(threads)")}
        if not {"id", "rollout_path"} <= columns:
            return routes
        for start in range(0, len(chats), 500):
            ids = [entry["id"] for entry in chats[start:start + 500]]
            slots = ",".join("?" for _ in ids)
            for public, path in db.execute(f"SELECT id, rollout_path FROM threads WHERE id IN ({slots})", ids):
                if not isinstance(path, str) or "_" not in path:
                    continue
                # Require both UUIDs to belong to this exact rollout filename.
                match = ROLLOUT_HISTORY.fullmatch(Path(path).name)
                if match and match[1].lower() == public and match[2].lower() != public:
                    routes[public] = match[2].lower()
    return routes


def session(db, entry, has_completed_at, history_id=None):
    thread_id = entry["id"]
    source = history_id or thread_id
    row = db.execute(
        "SELECT turn_id, status, started_at FROM thread_turns "
        "WHERE thread_id=? ORDER BY rollout_ordinal DESC LIMIT 1", (source,)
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
        "ORDER BY rollout_ordinal DESC LIMIT 1", (source,)
    ).fetchone()
    result = {
        "id": thread_id, "title": entry["title"], "state": state,
        "parent": entry["parent"], "group": entry["group"],
        "started": row["started_at"] if row else None,
        "last": dict(last) if last else None,
    }
    if entry.get("ancestors"):
        result["ancestors"] = entry["ancestors"]
    if history_id and last:
        # The menu can recognize a pre-upgrade result without losing a live completion.
        prior = db.execute(
            "SELECT turn_id FROM thread_turns WHERE thread_id=? "
            "AND status IN ('completed','interrupted','failed') "
            "ORDER BY rollout_ordinal DESC LIMIT 1", (thread_id,)
        ).fetchone()
        if prior and prior[0] != last["id"]:
            result["previousHistoryTurnID"] = prior[0]
    # A newly switched history can still be waiting for its first projected row.
    if row is None and not history_id:
        result["empty"] = True
    return result


def snapshot():
    chats = list(tracked_sessions())
    threads = []
    if chats:
        routes = history_routes(chats)
        with closing(sqlite3.connect(HISTORY, uri=True, timeout=1)) as db:
            db.row_factory = sqlite3.Row
            db.execute("BEGIN")
            columns = {col["name"] for col in db.execute("PRAGMA table_info(thread_turns)")}
            threads = [session(db, entry, "completed_at" in columns, routes.get(entry["id"]))
                       for entry in chats]
        unread = unread_ids()
        for thread in threads:
            if thread["id"] in unread:
                thread["unread"] = True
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
