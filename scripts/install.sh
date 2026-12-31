#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $EUID == 0 || -z $HOME || $HOME == / ]]; then
    echo "Run this from your own macOS account without sudo." >&2
    exit 1
fi

domain="gui/$UID"
app="$HOME/Applications/Temple Threads.app"
support="$HOME/Library/Application Support/Temple Threads"
agents="$HOME/Library/LaunchAgents"
ui="com.local.temple-threads"
# Preserve the original dashboard label so upgrades don't start two servers.
dashboard="com.local.codex-four-thread-dashboard"

if [[ -L "$app" || ( -e "$app" && "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != "$ui" ) ]]; then
    echo "A different app or symlink already exists at $app." >&2
    exit 1
fi

scripts/build.sh
umask 077
mkdir -p "$HOME/Applications" "$support" "$agents"
stage=$(mktemp -d "$HOME/Applications/.temple-install.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
ditto "build/Temple Threads.app" "$stage/new.app"
codesign --verify --strict "$stage/new.app"
version=$(plutil -extract CFBundleShortVersionString raw "$stage/new.app/Contents/Info.plist")

/usr/bin/python3 -I -B - "$stage" "$app" "$ui" "$dashboard" <<'PY'
from pathlib import Path
import plistlib
import sys

stage, app, ui, dashboard = sys.argv[1:]
contents = Path(app) / "Contents"

def agent(label, arguments, keep_alive):
    job = dict(Label=label, ProgramArguments=arguments, RunAtLoad=True,
               KeepAlive=keep_alive, LimitLoadToSessionType="Aqua")
    (Path(stage) / (label + ".plist")).write_bytes(plistlib.dumps(job))

agent(ui, [str(contents / "MacOS/TempleThreads")], {"SuccessfulExit": False})
agent(dashboard, ["/usr/bin/python3", "-I", "-B", str(contents / "Resources/serve.py")], True)
PY

if [[ ! -e "$support/tracked.json" ]]; then
    (set -C; printf '[]\n' > "$support/tracked.json")
fi

# launchctl bootstrap can succeed even if the job exits immediately. Verify
# the dashboard before launching the menu, then check both together.
wait_for_jobs() {
    /usr/bin/python3 -I -B - "$domain" "$dashboard" "$ui" "$version" "$1" <<'PY_READY'
from http.client import HTTPConnection, HTTPException
import json
import re
import signal
import subprocess
import sys
import time

domain, dashboard, ui, version, current = sys.argv[1:]

def running_pid(label):
    try:
        result = subprocess.run(["launchctl", "print", domain + "/" + label],
                                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                text=True, timeout=1)
    except subprocess.TimeoutExpired:
        return None
    if result.returncode or not re.search(r"^\s*state = running$", result.stdout, re.M):
        return None
    match = re.search(r"^\s*pid = (\d+)$", result.stdout, re.M)
    return int(match[1]) if match else None

# A socket timeout only bounds inactivity. Also cap a slow partial reply.
signal.signal(signal.SIGALRM, lambda *_: sys.exit("Timed out checking the local service on port 8764."))
signal.alarm(15)
deadline = time.monotonic() + 12
previous = None
while True:
    issue = "Port 8764 is in use by another service or version. Free it and retry."
    client = HTTPConnection("127.0.0.1", 8764, timeout=0.5)
    try:
        client.request("GET", "/health")
        response = client.getresponse()
        info = json.loads(response.read(4096))
        if (response.status == 200 and isinstance(info, dict)
                and info.get("service") == "temple-threads" and info.get("version") == version
                and type(info.get("pid")) is int and info["pid"] == running_pid(dashboard)):
            if current == dashboard:
                break
            menu_pid = running_pid(ui)
            if menu_pid and previous == (info["pid"], menu_pid):
                break
            previous = (info["pid"], menu_pid)
            issue = "The menu bar app did not stay running. Retry from your macOS login session."
    except ConnectionRefusedError:
        issue = "The dashboard did not start on port 8764. Check the dashboard login agent."
    except (OSError, HTTPException, ValueError, RecursionError):
        pass
    finally:
        client.close()
    if time.monotonic() >= deadline:
        sys.exit(issue)
    time.sleep(0.25)
PY_READY
}

# bootout can return before launchd frees the label, or race with a job
# disappearing. Check for removal before bootstrapping either version.
stop_job() {
    local target="$1" detail result=0 attempt
    detail=$(launchctl bootout "$target" 2>&1) || result=$?
    for ((attempt = 0; attempt < 50; attempt++)); do
        if ! launchctl print "$target" >/dev/null 2>&1; then
            return 0
        fi
        sleep 0.1
    done
    echo "Timed out removing $target. $detail" >&2
    if ((result != 0)); then return "$result"; fi
    return 1
}

# Keep the old app and both agents until the new pair is ready.
rollback() {
    trap - EXIT
    echo "Installation failed. Restoring the previous installation from $stage." >&2
    for label in "$ui" "$dashboard"; do
        if [[ ! -f "$stage/$label.plist" ]] && launchctl print "$domain/$label" >/dev/null 2>&1; then
            stop_job "$domain/$label"
        fi
    done
    if [[ ! -d "$stage/new.app" ]]; then
        mv "$app" "$stage/new.app"
    fi
    if [[ -d "$stage/previous.app" ]]; then
        mv "$stage/previous.app" "$app"
    fi
    if [[ -f "$stage/tracked.backup" ]]; then
        mv -f "$stage/tracked.backup" "$support/tracked.json"
    fi
    for label in "$dashboard" "$ui"; do
        if [[ -f "$stage/$label.backup" ]]; then
            mv -f "$stage/$label.backup" "$agents/$label.plist"
            if [[ -f "$stage/$label.stopped" ]]; then
                launchctl bootstrap "$domain" "$agents/$label.plist"
            fi
        elif [[ ! -f "$stage/$label.plist" ]]; then
            rm -f "$agents/$label.plist"
        fi
    done
    rm -rf "$stage"
}

trap rollback EXIT
for label in "$ui" "$dashboard"; do
    if [[ -f "$agents/$label.plist" ]]; then
        cp -p "$agents/$label.plist" "$stage/$label.backup"
    fi
    if launchctl print "$domain/$label" >/dev/null 2>&1; then
        stop_job "$domain/$label"
        touch "$stage/$label.stopped"
    fi
done
if [[ -d "$app" ]]; then
    mv "$app" "$stage/previous.app"
fi
mv "$stage/new.app" "$app"
for label in "$dashboard" "$ui"; do
    if [[ "$label" == "$ui" ]]; then
        # The new UI may migrate the list before it finishes launching.
        cp -p "$support/tracked.json" "$stage/tracked.tmp"
        mv "$stage/tracked.tmp" "$stage/tracked.backup"
    fi
    mv -f "$stage/$label.plist" "$agents/$label.plist"
    launchctl bootstrap "$domain" "$agents/$label.plist"
    wait_for_jobs "$label"
done
trap 'rm -rf "$stage"' EXIT

echo "Installed $app. Open the menu bar icon and choose Add side chats…"
echo "Dashboard URL http://127.0.0.1:8764/"
